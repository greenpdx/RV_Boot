// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RVDB_CSR
// Debug mode state for RV_CORE (RISC-V debug spec 0.13 and 1.0, no
// program buffer). Holds dcsr, dpc and two execute triggers, decides
// when the core must halt, and gives the PC and privilege to resume with.
// These CSRs are reached only by the debugger (RVDB_DEBUG_MODULE through
// the core debug port), never by instructions, so a program that reads
// dcsr or tselect gets an illegal instruction.
//
//   0x7B0 dcsr     [31:28] debugver 4, [15] ebreakm, [12] ebreaku,
//                  [11] stepie, [8:6] cause, [2] step, [1:0] prv (0 or 3)
//                  stopcount, stoptime and the rest read 0
//   0x7B1 dpc      PC to resume at, bits 1:0 always 0
//   0x7A0 tselect  0 or 1, a larger write is ignored (reads back old)
//   0x7A1 tdata1   mcontrol (type 2), dmode 1, action 1 (enter debug),
//                  match 0 (equal), only execute, m and u are writable,
//                  hit is set when the trigger fires
//   0x7A2 tdata2   address to match against the PC
//   0x7A4 tinfo    0x4, only type 2
//
// Halting, checked by RV_CONTROL_FSM at the start of FETCH (o_Halt_Now)
//   cause 2 trigger    an enabled trigger matches the PC at FETCH
//   cause 1 ebreak     o_Ebreak_Debug tells the FSM to halt on ebreak
//                      instead of trapping (ebreakm in M, ebreaku in U),
//                      this entry comes from EXEC so it is never mixed
//                      up with a trigger
//   cause 5 resethalt  haltreq already set at the first fetch after reset
//   cause 3 haltreq    the debugger asks
//   cause 4 step       one instruction (or a trap entry) done after a
//                      resume with step set, lowest priority
// On entry (i_Enter_Debug) dpc gets the PC, cause and prv are saved.
// On resume dpc goes to the PC and prv to the privilege (o_Resume and
// o_Resume_Priv_M). While stepping with stepie 0 interrupts are held off
// (o_IRQ_Mask), and o_Dbg_Wake lets WFI finish as a NOP.

module RVDB_CSR (
    input             i_Clk,
    input             i_Rst,
    /* from the core */
    input      [31:0] i_PC,
    input             i_Priv_M,
    input             i_PC_Write,
    input             i_Enter_Debug,
    input             i_Enter_Ebreak,
    input             i_Halted,
    /* from the debug module */
    input             i_Halt_Req,
    input             i_Resume_Req,
    input      [11:0] i_CSR_Addr,
    input      [31:0] i_CSR_Wdata,
    input             i_CSR_Write,
    output reg [31:0] o_CSR_Rdata,
    output            o_CSR_Hit,
    /* to the core */
    output            o_Halt_Now,
    output            o_Ebreak_Debug,
    output            o_Resume,
    output     [31:0] o_Dpc,
    output            o_Resume_Priv_M,
    output            o_IRQ_Mask,
    output            o_Dbg_Wake
);
    localparam [11:0] c_DCSR = 12'h7B0, c_DPC = 12'h7B1;
    localparam [11:0] c_TSELECT = 12'h7A0, c_TDATA1 = 12'h7A1, c_TDATA2 = 12'h7A2, c_TINFO = 12'h7A4;

    reg        r_Ebreakm, r_Ebreaku, r_Stepie, r_Step;
    reg [2:0]  r_Cause;
    reg [1:0]  r_Prv;
    reg [31:0] r_Dpc;
    reg        r_Tsel;
    reg        r_M0, r_U0, r_X0, r_Hit0;
    reg        r_M1, r_U1, r_X1, r_Hit1;
    reg [31:0] r_Tdata2_0, r_Tdata2_1;
    reg        r_Stepping, r_Ran, r_First;

    wire w_Trig0 = r_X0 && (i_Priv_M ? r_M0 : r_U0) && (i_PC == r_Tdata2_0);
    wire w_Trig1 = r_X1 && (i_Priv_M ? r_M1 : r_U1) && (i_PC == r_Tdata2_1);
    wire w_Trig  = w_Trig0 | w_Trig1;
    wire w_Step_Done = r_Stepping & r_Ran;

    assign o_Halt_Now     = !i_Halted && (w_Trig || i_Halt_Req || w_Step_Done);
    assign o_Ebreak_Debug = i_Priv_M ? r_Ebreakm : r_Ebreaku;
    assign o_Resume       = i_Resume_Req && i_Halted;
    assign o_Dpc          = r_Dpc;
    assign o_Resume_Priv_M = (r_Prv == 2'd3);
    assign o_IRQ_Mask     = r_Stepping && !r_Stepie;
    assign o_Dbg_Wake     = i_Halt_Req || r_Stepping;

    /* cause on entry, by priority */
    wire [2:0] w_Cause = i_Enter_Ebreak             ? 3'd1 :
                         w_Trig                     ? 3'd2 :
                         (i_Halt_Req && r_First)    ? 3'd5 :
                         i_Halt_Req                 ? 3'd3 : 3'd4;

    wire [31:0] w_Dcsr  = {4'd4, 12'b0, r_Ebreakm, 2'b0, r_Ebreaku, r_Stepie, 2'b0, r_Cause, 3'b0, r_Step, r_Prv};
    wire [31:0] w_Tdata1 = r_Tsel ? {4'd2, 1'b1, 6'd0, r_Hit1, 4'b0, 4'd1, 5'b0, r_M1, 2'b0, r_U1, r_X1, 2'b0}
                                  : {4'd2, 1'b1, 6'd0, r_Hit0, 4'b0, 4'd1, 5'b0, r_M0, 2'b0, r_U0, r_X0, 2'b0};

    assign o_CSR_Hit = (i_CSR_Addr == c_DCSR) || (i_CSR_Addr == c_DPC) || (i_CSR_Addr == c_TSELECT) ||
                       (i_CSR_Addr == c_TDATA1) || (i_CSR_Addr == c_TDATA2) || (i_CSR_Addr == c_TINFO);

    always @(*) begin
        case (i_CSR_Addr)
            c_DCSR:    o_CSR_Rdata = w_Dcsr;
            c_DPC:     o_CSR_Rdata = r_Dpc;
            c_TSELECT: o_CSR_Rdata = {31'b0, r_Tsel};
            c_TDATA1:  o_CSR_Rdata = w_Tdata1;
            c_TDATA2:  o_CSR_Rdata = r_Tsel ? r_Tdata2_1 : r_Tdata2_0;
            c_TINFO:   o_CSR_Rdata = 32'h0000_0004;
            default:   o_CSR_Rdata = 32'b0;
        endcase
    end

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Ebreakm <= 1'b0;  r_Ebreaku <= 1'b0;  r_Stepie <= 1'b0;  r_Step <= 1'b0;
            r_Cause   <= 3'd0;  r_Prv     <= 2'd3;  r_Dpc    <= 32'b0;
            r_Tsel    <= 1'b0;
            r_M0 <= 1'b0; r_U0 <= 1'b0; r_X0 <= 1'b0; r_Hit0 <= 1'b0; r_Tdata2_0 <= 32'b0;
            r_M1 <= 1'b0; r_U1 <= 1'b0; r_X1 <= 1'b0; r_Hit1 <= 1'b0; r_Tdata2_1 <= 32'b0;
            r_Stepping <= 1'b0; r_Ran <= 1'b0; r_First <= 1'b1;
        end
        else begin
            if (i_PC_Write) r_First <= 1'b0;
            if (r_Stepping && i_PC_Write) r_Ran <= 1'b1;

            if (i_Enter_Debug) begin
                r_Dpc      <= i_PC;
                r_Cause    <= w_Cause;
                r_Prv      <= i_Priv_M ? 2'd3 : 2'd0;
                r_Stepping <= 1'b0;
                r_Ran      <= 1'b0;
                r_First    <= 1'b0;
                if (w_Trig0 && !i_Enter_Ebreak) r_Hit0 <= 1'b1;
                if (w_Trig1 && !i_Enter_Ebreak) r_Hit1 <= 1'b1;
            end
            else if (o_Resume) begin
                r_Stepping <= r_Step;
                r_Ran      <= 1'b0;
            end

            if (i_CSR_Write && i_Halted) begin
                case (i_CSR_Addr)
                    c_DCSR: begin
                        r_Ebreakm <= i_CSR_Wdata[15];
                        r_Ebreaku <= i_CSR_Wdata[12];
                        r_Stepie  <= i_CSR_Wdata[11];
                        r_Step    <= i_CSR_Wdata[2];
                        if (i_CSR_Wdata[1:0] == 2'd0 || i_CSR_Wdata[1:0] == 2'd3) r_Prv <= i_CSR_Wdata[1:0];
                    end
                    c_DPC:     r_Dpc <= {i_CSR_Wdata[31:2], 2'b00};
                    c_TSELECT: if (i_CSR_Wdata < 32'd2) r_Tsel <= i_CSR_Wdata[0];
                    c_TDATA1: begin
                        /* type 0 or 2 written, anything else keeps type 2 with execute off */
                        if (r_Tsel) begin
                            r_M1 <= i_CSR_Wdata[6]; r_U1 <= i_CSR_Wdata[3]; r_X1 <= i_CSR_Wdata[2]; r_Hit1 <= i_CSR_Wdata[20];
                        end
                        else begin
                            r_M0 <= i_CSR_Wdata[6]; r_U0 <= i_CSR_Wdata[3]; r_X0 <= i_CSR_Wdata[2]; r_Hit0 <= i_CSR_Wdata[20];
                        end
                    end
                    c_TDATA2: if (r_Tsel) r_Tdata2_1 <= i_CSR_Wdata; else r_Tdata2_0 <= i_CSR_Wdata;
                    default: ;
                endcase
            end
        end
    end

endmodule
