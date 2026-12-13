// verilator lint_off UNUSED
// RV_CSR_FILE
// Machine mode CSRs for RV32I (Zicsr), with trap entry and MRET. The core
// runs in Machine mode only; there is no User mode and no PMP.
//
// There are no cycle or instruction counters. mcycle, minstret and their
// user views read 0 and ignore writes, mcounteren and mcountinhibit read
// 0. Software takes time from mtime in RV_TIMER.
//
// Configuration
//   Everything that the privileged spec leaves to the implementation is a
//   parameter below. Change the parameter, not the logic.
//
//   P_MISA             value read from misa (read-only), default 4000_0103 is
//                      MXL=1 (32-bit) with A, B and I
//   P_MVENDORID ...    ID registers (read-only)
//   P_MTVEC_RESET      mtvec after reset
//   P_MTVEC_VECTORED   1 allows mtvec MODE = 1 (vectored), 0 forces direct
//   P_IRQ_MASK         which interrupt bits exist in mie and mip, default 0888
//                      is MSI MTI MEI: bit 3 MSI, bit 7 MTI, bit 11 MEI
//
// Interface
//   CSR instruction  i_CSR_Access is high while a CSR instruction is being
//                    executed. o_CSR_Illegal is combinational from it.
//                    i_CSR_Commit is the one-clock write strobe. The write
//                    only happens if the access is legal.
//   i_CSR_Op         funct3[1:0] of the instruction, 01 RW, 10 RS, 11 RC
//   i_CSR_Src_Zero   rs1 field (or zimm) is 0, so RS and RC do not write
//   i_CSR_Wdata      rs1 value or zimm, chosen outside this block
//   Trap             i_Trap_Take for one clock saves mepc, mcause, mtval
//   MRET             i_Mret for one clock restores mstatus.MIE
//   Priority         trap, then MRET, then CSR write
//
// mstatus  MIE (bit 3), MPIE (bit 7); MPP (bits 12:11) always reads 11,
//          Machine mode, the only mode there is.

module RV_CSR_FILE #(
    parameter [31:0] P_MISA           = 32'h4000_0103,
    parameter [31:0] P_MVENDORID      = 32'h0000_0000,
    parameter [31:0] P_MARCHID        = 32'h0000_0000,
    parameter [31:0] P_MIMPID         = 32'h0000_0000,
    parameter [31:0] P_MHARTID        = 32'h0000_0000,
    parameter [31:0] P_MCONFIGPTR     = 32'h0000_0000,
    parameter [31:0] P_MTVEC_RESET    = 32'h0000_0000,
    parameter        P_MTVEC_VECTORED = 1,
    parameter [31:0] P_IRQ_MASK       = 32'h0000_0888
) (
    input             i_Clk,
    input             i_Rst,
    input      [11:0] i_CSR_Addr,
    input             i_CSR_Access,
    input      [1:0]  i_CSR_Op,
    input             i_CSR_Src_Zero,
    input             i_CSR_Commit,
    input      [31:0] i_CSR_Wdata,
    input             i_Trap_Take,
    input      [31:0] i_Trap_Cause,
    input      [31:0] i_Trap_PC,
    input      [31:0] i_Trap_Value,
    input             i_Mret,
    input      [31:0] i_IRQ_Hw,
    output reg [31:0] o_CSR_Rdata,
    output            o_CSR_Illegal,
    output     [31:0] o_Mtvec,
    output     [31:0] o_Mepc,
    output            o_MIE_Global,
    output     [31:0] o_Mie,
    output     [31:0] o_Mip,
    output     [31:0] o_IRQ_Ready
);
    /* CSR addresses */
    localparam c_MSTATUS       = 12'h300;
    localparam c_MISA          = 12'h301;
    localparam c_MIE           = 12'h304;
    localparam c_MTVEC         = 12'h305;
    localparam c_MCOUNTEREN    = 12'h306;
    localparam c_MENVCFG       = 12'h30A;
    localparam c_MSTATUSH      = 12'h310;
    localparam c_MENVCFGH      = 12'h31A;
    localparam c_MCOUNTINHIBIT = 12'h320;
    localparam c_MSCRATCH      = 12'h340;
    localparam c_MEPC          = 12'h341;
    localparam c_MCAUSE        = 12'h342;
    localparam c_MTVAL         = 12'h343;
    localparam c_MIP           = 12'h344;
    localparam c_MCYCLE        = 12'hB00;
    localparam c_MINSTRET      = 12'hB02;
    localparam c_MCYCLEH       = 12'hB80;
    localparam c_MINSTRETH     = 12'hB82;
    localparam c_CYCLE         = 12'hC00;
    localparam c_INSTRET       = 12'hC02;
    localparam c_CYCLEH        = 12'hC80;
    localparam c_INSTRETH      = 12'hC82;
    localparam c_MVENDORID     = 12'hF11;
    localparam c_MARCHID       = 12'hF12;
    localparam c_MIMPID        = 12'hF13;
    localparam c_MHARTID       = 12'hF14;
    localparam c_MCONFIGPTR    = 12'hF15;

    /* CSR operations, funct3[1:0] */
    localparam c_OP_RW = 2'b01;
    localparam c_OP_RS = 2'b10;
    localparam c_OP_RC = 2'b11;

    /* State */
    reg        r_MIE, r_MPIE;
    reg [31:0] r_Mie;
    reg [31:0] r_Mtvec;
    reg [31:0] r_Mscratch;
    reg [31:0] r_Mepc;
    reg [31:0] r_Mcause;
    reg [31:0] r_Mtval;

    wire [31:0] w_Mstatus = ({31'b0, r_MIE}  << 3) |
                            ({31'b0, r_MPIE} << 7) |
                            (32'd3 << 11);          // MPP = M, the only mode
    wire [31:0] w_Mip     = i_IRQ_Hw & P_IRQ_MASK;

    /* ---------------- Read and legality ---------------- */
    reg w_Known;

    always @(*) begin
        w_Known     = 1'b1;
        o_CSR_Rdata = 32'b0;
        case (i_CSR_Addr)
            c_MSTATUS:       o_CSR_Rdata = w_Mstatus;
            c_MISA:          o_CSR_Rdata = P_MISA;
            c_MIE:           o_CSR_Rdata = r_Mie;
            c_MTVEC:         o_CSR_Rdata = r_Mtvec;
            c_MCOUNTEREN,
            c_MCOUNTINHIBIT,
            c_MENVCFG,
            c_MENVCFGH,
            c_MSTATUSH:      o_CSR_Rdata = 32'b0;
            c_MSCRATCH:      o_CSR_Rdata = r_Mscratch;
            c_MEPC:          o_CSR_Rdata = r_Mepc;
            c_MCAUSE:        o_CSR_Rdata = r_Mcause;
            c_MTVAL:         o_CSR_Rdata = r_Mtval;
            c_MIP:           o_CSR_Rdata = w_Mip;
            c_MCYCLE, c_MCYCLEH, c_MINSTRET, c_MINSTRETH,
            c_CYCLE, c_CYCLEH, c_INSTRET, c_INSTRETH:
                             o_CSR_Rdata = 32'b0;       // no counters, read 0
            c_MVENDORID:     o_CSR_Rdata = P_MVENDORID;
            c_MARCHID:       o_CSR_Rdata = P_MARCHID;
            c_MIMPID:        o_CSR_Rdata = P_MIMPID;
            c_MHARTID:       o_CSR_Rdata = P_MHARTID;
            c_MCONFIGPTR:    o_CSR_Rdata = P_MCONFIGPTR;
            default: begin
                // the HPM counters and events exist and read 0
                if ((i_CSR_Addr >= 12'hB03 && i_CSR_Addr <= 12'hB1F) ||
                    (i_CSR_Addr >= 12'hB83 && i_CSR_Addr <= 12'hB9F) ||
                    (i_CSR_Addr >= 12'h323 && i_CSR_Addr <= 12'h33F) ||
                    (i_CSR_Addr >= 12'hC03 && i_CSR_Addr <= 12'hC1F) ||
                    (i_CSR_Addr >= 12'hC83 && i_CSR_Addr <= 12'hC9F))
                    o_CSR_Rdata = 32'b0;
                else
                    w_Known = 1'b0;
            end
        endcase
    end

    /* Writes happen for RW always, for RS and RC only when the source is not 0 */
    wire w_Write_Intent = (i_CSR_Op == c_OP_RW) || !i_CSR_Src_Zero;

    /* addr[11:10] = 11 means read-only */
    wire w_RO_Fail = (i_CSR_Addr[11:10] == 2'b11) && w_Write_Intent;

    assign o_CSR_Illegal = i_CSR_Access && (!w_Known || w_RO_Fail);

    wire w_Do_Write = i_CSR_Commit && i_CSR_Access && w_Write_Intent && !o_CSR_Illegal;

    reg [31:0] w_New;
    always @(*) begin
        case (i_CSR_Op)
            c_OP_RS: w_New = o_CSR_Rdata | i_CSR_Wdata;
            c_OP_RC: w_New = o_CSR_Rdata & ~i_CSR_Wdata;
            default: w_New = i_CSR_Wdata;
        endcase
    end

    /* ---------------- Sequential ---------------- */
    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_MIE      <= 1'b0;
            r_MPIE     <= 1'b0;
            r_Mie      <= 32'b0;
            r_Mtvec    <= P_MTVEC_RESET;
            r_Mscratch <= 32'b0;
            r_Mepc     <= 32'b0;
            r_Mcause   <= 32'b0;
            r_Mtval    <= 32'b0;
        end
        else if (i_Trap_Take) begin
            r_Mepc   <= {i_Trap_PC[31:2], 2'b00};
            r_Mcause <= i_Trap_Cause;
            r_Mtval  <= i_Trap_Value;
            r_MPIE   <= r_MIE;
            r_MIE    <= 1'b0;
        end
        else if (i_Mret) begin
            r_MIE    <= r_MPIE;
            r_MPIE   <= 1'b1;
        end
        else if (w_Do_Write) begin
            case (i_CSR_Addr)
                c_MSTATUS: begin
                    r_MIE  <= w_New[3];
                    r_MPIE <= w_New[7];
                end
                c_MIE:      r_Mie      <= w_New & P_IRQ_MASK;
                c_MTVEC: begin
                    // MODE is WARL, 0 direct, 1 vectored if enabled, others keep the old MODE
                    if (w_New[1:0] == 2'b00 || (w_New[1:0] == 2'b01 && P_MTVEC_VECTORED))
                        r_Mtvec <= w_New;
                    else
                        r_Mtvec <= {w_New[31:2], r_Mtvec[1:0]};
                end
                c_MSCRATCH: r_Mscratch <= w_New;
                c_MEPC:     r_Mepc     <= {w_New[31:2], 2'b00};   // no C extension
                c_MCAUSE:   r_Mcause   <= w_New;
                c_MTVAL:    r_Mtval    <= w_New;
                default: ;     // read-only zero registers ignore writes
            endcase
        end
    end

    /* ---------------- Outputs ---------------- */
    assign o_Mtvec      = r_Mtvec;
    assign o_Mepc       = r_Mepc;
    assign o_MIE_Global = r_MIE;
    assign o_Mie        = r_Mie;
    assign o_Mip        = w_Mip;
    assign o_IRQ_Ready  = r_MIE ? (w_Mip & r_Mie) : 32'b0;

endmodule
