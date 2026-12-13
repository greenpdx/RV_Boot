// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RVDB_DEBUG_MODULE
// RISC-V Debug Module (debug spec 0.13.2, dmstatus version 2), one hart,
// no program buffer. Registers are reached over DMI from RVDB_DTM.
// Works with OpenOCD and GDB, which use abstract register access for
// registers and system bus access (SBA) for memory.
//
// DMI registers
//   0x04 data0       argument and result of abstract commands
//   0x10 dmcontrol   [31] haltreq (held while 1), [30] resumereq,
//                    [28] ackhavereset, [25:16] hartsel (only 0 exists),
//                    [3] setresethaltreq, [2] clrresethaltreq,
//                    [1] ndmreset, [0] dmactive
//   0x11 dmstatus    version 2, authenticated, hasresethaltreq, all and
//                    any of halted, running, unavail, nonexistent,
//                    resumeack, havereset
//   0x12 hartinfo    0
//   0x16 abstractcs  [28:24] progbufsize 0, [12] busy, [10:8] cmderr
//                    (write 1 to clear), [3:0] datacount 1
//   0x17 command     Access Register only, 32 bit (aarsize 2), transfer,
//                    write, aarpostincrement, regno 0x0000 to 0x0FFF CSR
//                    and 0x1000 to 0x101F GPR. postexec, other sizes and
//                    other command types give cmderr 2. A command while
//                    the hart runs gives cmderr 4, a bad regno cmderr 3.
//   0x38 sbcs        sbversion 1, sbasize 32, 8, 16 and 32 bit access,
//                    sbreadonaddr, sbreadondata, sbautoincrement,
//                    sbbusy, sbbusyerror and sberror (write 1 to clear)
//   0x39 sbaddress0
//   0x3C sbdata0
//   0x40 haltsum0    bit 0 is the hart halted
//
// System bus access goes out on o_SB_*, RV_SOC gives it the bus while the
// core is halted. sberror 2 is a bus error, 3 misaligned, 4 a size that
// does not exist, 7 an access while the hart runs (halted only for now).
//
// dmactive 0 holds everything here in reset, so the debugger must set it
// first. ndmreset resets the whole SoC but not the debug logic.
// resethaltreq makes the hart halt at its first fetch after any reset.
// The DM itself is reset only by i_Rst (power on reset of the chip).

module RVDB_DEBUG_MODULE (
    input             i_Clk,
    input             i_Rst,
    /* DMI from RVDB_DTM */
    input             i_DMI_Req,
    input      [6:0]  i_DMI_Addr,
    input      [31:0] i_DMI_Wdata,
    input      [1:0]  i_DMI_Op,
    output reg        o_DMI_Ack,
    output reg [31:0] o_DMI_Rdata,
    output     [1:0]  o_DMI_Resp,
    /* core debug port */
    output            o_Halt_Req,
    output reg        o_Resume_Req,
    output reg [15:0] o_Regno,
    output            o_Reg_Access,
    output            o_Reg_Write,
    output     [31:0] o_Reg_Wdata,
    input      [31:0] i_Reg_Rdata,
    input             i_Reg_Err,
    input             i_Halted,
    input             i_Core_In_Reset,
    output            o_Ndm_Reset,
    /* system bus master */
    output reg        o_SB_Req,
    output reg        o_SB_Write,
    output reg [31:0] o_SB_Addr,
    output reg [31:0] o_SB_Wdata,
    output reg [3:0]  o_SB_BE,
    input      [31:0] i_SB_Rdata,
    input             i_SB_Ready,
    input             i_SB_Err
);
    localparam [6:0] A_DATA0 = 7'h04, A_DMCONTROL = 7'h10, A_DMSTATUS = 7'h11, A_HARTINFO = 7'h12;
    localparam [6:0] A_ABSTRACTCS = 7'h16, A_COMMAND = 7'h17;
    localparam [6:0] A_SBCS = 7'h38, A_SBADDRESS0 = 7'h39, A_SBDATA0 = 7'h3C, A_HALTSUM0 = 7'h40;

    reg        r_Active;
    reg        r_Haltreq;
    reg        r_Ndmreset;
    reg [9:0]  r_Hartsel;
    reg        r_Reset_Haltreq;
    reg        r_Halt_After_Reset;
    reg        r_Havereset;
    reg        r_Resumeack;
    reg        r_Resume_Pending;
    reg [31:0] r_Data0;
    reg [2:0]  r_Cmderr;
    reg        r_Cmd_Go;
    reg        r_Cmd_Write;
    reg        r_Cmd_Transfer;
    reg        r_Cmd_Postinc;
    /* SBA */
    reg [31:0] r_Sb_Addr;
    reg [31:0] r_Sb_Data;
    reg [2:0]  r_Sb_Access;
    reg        r_Sb_Autoinc;
    reg        r_Sb_Read_On_Addr;
    reg        r_Sb_Read_On_Data;
    reg [2:0]  r_Sb_Error;
    reg        r_Sb_Busy_Error;
    reg        r_Sb_Busy;
    reg        r_Sb_Is_Write;

    wire w_Hart_Ok   = (r_Hartsel == 10'd0);
    wire w_Halted    = w_Hart_Ok && i_Halted && !i_Core_In_Reset;
    wire w_Running   = w_Hart_Ok && !i_Halted && !i_Core_In_Reset;
    wire w_Unavail   = w_Hart_Ok && i_Core_In_Reset;
    wire w_Rsmack    = w_Hart_Ok && r_Resumeack;
    wire w_Haverst   = w_Hart_Ok && r_Havereset;
    wire w_Nonexist  = !w_Hart_Ok;

    wire [31:0] w_Dmcontrol = {6'b0, r_Hartsel, 14'b0, r_Ndmreset, r_Active};
    wire [31:0] w_Dmstatus  = {9'b0, 1'b0, 2'b0, w_Haverst, w_Haverst, w_Rsmack, w_Rsmack,
                               w_Nonexist, w_Nonexist, w_Unavail, w_Unavail, w_Running, w_Running,
                               w_Halted, w_Halted, 1'b1, 1'b0, 1'b1, 1'b0, 4'd2};
    wire [31:0] w_Abstractcs = {3'b0, 5'd0, 11'b0, r_Cmd_Go, 1'b0, r_Cmderr, 4'b0, 4'd1};
    wire [31:0] w_Sbcs = {3'd1, 6'b0, r_Sb_Busy_Error, r_Sb_Busy, r_Sb_Read_On_Addr, r_Sb_Access,
                          r_Sb_Autoinc, r_Sb_Read_On_Data, r_Sb_Error, 7'd32, 5'b00111};

    assign o_Halt_Req  = r_Active && w_Hart_Ok && (r_Haltreq || r_Halt_After_Reset);
    assign o_Ndm_Reset = r_Active && r_Ndmreset;
    assign o_Reg_Wdata = r_Data0;
    /* the register access happens in the one clock the command runs, the
       core answers at once (o_Dbg_Rdata, o_Dbg_Err) and writes at the edge */
    assign o_Reg_Access = r_Cmd_Go && r_Cmd_Transfer;
    assign o_Reg_Write  = r_Cmd_Go && r_Cmd_Transfer && r_Cmd_Write;
    assign o_DMI_Resp  = 2'd0;

    /* SBA size and lanes. A write to sbaddress0 that starts a read uses
       the new address at once (w_Sb_A). */
    wire        w_Addr_Wr = i_DMI_Req && i_DMI_Op == 2'd2 && i_DMI_Addr == A_SBADDRESS0;
    wire [31:0] w_Sb_A    = w_Addr_Wr ? i_DMI_Wdata : r_Sb_Addr;
    wire [31:0] w_Sb_Step = (r_Sb_Access == 3'd0) ? 32'd1 : (r_Sb_Access == 3'd1) ? 32'd2 : 32'd4;
    wire        w_Sb_Size_Ok = (r_Sb_Access <= 3'd2);
    wire        w_Sb_Align_Ok = (r_Sb_Access == 3'd0) ||
                                (r_Sb_Access == 3'd1 && w_Sb_A[0] == 1'b0) ||
                                (r_Sb_Access == 3'd2 && w_Sb_A[1:0] == 2'b00);
    wire [3:0]  w_Sb_BE = (r_Sb_Access == 3'd0) ? (4'b0001 << w_Sb_A[1:0]) :
                          (r_Sb_Access == 3'd1) ? (w_Sb_A[1] ? 4'b1100 : 4'b0011) : 4'b1111;
    wire [31:0] w_Sb_Shift_Rd = i_SB_Rdata >> {r_Sb_Addr[1:0], 3'b000};
    wire [31:0] w_Sb_Rd = (r_Sb_Access == 3'd0) ? {24'b0, w_Sb_Shift_Rd[7:0]} :
                          (r_Sb_Access == 3'd1) ? {16'b0, w_Sb_Shift_Rd[15:0]} : i_SB_Rdata;

    /* start an SBA access, read or write, checks first */
    reg        t_Sb_Start;
    reg        t_Sb_Start_Write;
    always @(*) begin
        t_Sb_Start = 1'b0;
        t_Sb_Start_Write = 1'b0;
        if (i_DMI_Req && r_Active && i_DMI_Op == 2'd2 && !r_Sb_Busy && r_Sb_Error == 3'd0 && !r_Sb_Busy_Error) begin
            if (i_DMI_Addr == A_SBADDRESS0 && r_Sb_Read_On_Addr) t_Sb_Start = 1'b1;
            if (i_DMI_Addr == A_SBDATA0) begin t_Sb_Start = 1'b1; t_Sb_Start_Write = 1'b1; end
        end
        if (i_DMI_Req && r_Active && i_DMI_Op == 2'd1 && i_DMI_Addr == A_SBDATA0 &&
            !r_Sb_Busy && r_Sb_Error == 3'd0 && !r_Sb_Busy_Error && r_Sb_Read_On_Data)
            t_Sb_Start = 1'b1;
    end

    always @(*) begin
        case (i_DMI_Addr)
            A_DATA0:      o_DMI_Rdata = r_Data0;
            A_DMCONTROL:  o_DMI_Rdata = w_Dmcontrol;
            A_DMSTATUS:   o_DMI_Rdata = w_Dmstatus;
            A_HARTINFO:   o_DMI_Rdata = 32'b0;
            A_ABSTRACTCS: o_DMI_Rdata = w_Abstractcs;
            A_SBCS:       o_DMI_Rdata = w_Sbcs;
            A_SBADDRESS0: o_DMI_Rdata = r_Sb_Addr;
            A_SBDATA0:    o_DMI_Rdata = r_Sb_Data;
            A_HALTSUM0:   o_DMI_Rdata = {31'b0, w_Halted};
            default:      o_DMI_Rdata = 32'b0;
        endcase
        if (!r_Active && i_DMI_Addr != A_DMCONTROL) o_DMI_Rdata = 32'b0;
    end

    reg r_Was_In_Reset;
    reg r_Was_Halted;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Active <= 1'b0;
            o_DMI_Ack <= 1'b0;
        end
        else begin
            o_DMI_Ack <= i_DMI_Req;          /* every request answers the next clock */
            if (i_DMI_Req && i_DMI_Op == 2'd2 && i_DMI_Addr == A_DMCONTROL)
                r_Active <= i_DMI_Wdata[0];
        end
    end

    /* everything else is held in reset while dmactive is 0 */
    wire w_Dm_Rst = i_Rst || !r_Active;

    always @(posedge i_Clk or posedge w_Dm_Rst) begin
        if (w_Dm_Rst) begin
            r_Haltreq <= 1'b0;  r_Ndmreset <= 1'b0;  r_Hartsel <= 10'd0;
            r_Reset_Haltreq <= 1'b0;  r_Halt_After_Reset <= 1'b0;
            r_Havereset <= 1'b1;  r_Resumeack <= 1'b0;  r_Resume_Pending <= 1'b0;
            r_Data0 <= 32'b0;  r_Cmderr <= 3'd0;  r_Cmd_Go <= 1'b0;
            r_Cmd_Write <= 1'b0;  r_Cmd_Transfer <= 1'b0;  r_Cmd_Postinc <= 1'b0;
            o_Resume_Req <= 1'b0;  o_Regno <= 16'h0;
            r_Sb_Addr <= 32'b0;  r_Sb_Data <= 32'b0;  r_Sb_Access <= 3'd2;  r_Sb_Autoinc <= 1'b0;
            r_Sb_Read_On_Addr <= 1'b0;  r_Sb_Read_On_Data <= 1'b0;  r_Sb_Error <= 3'd0;
            r_Sb_Busy_Error <= 1'b0;  r_Sb_Busy <= 1'b0;  r_Sb_Is_Write <= 1'b0;
            o_SB_Req <= 1'b0;  o_SB_Write <= 1'b0;  o_SB_Addr <= 32'b0;  o_SB_Wdata <= 32'b0;  o_SB_BE <= 4'b0;
            r_Was_In_Reset <= 1'b0;  r_Was_Halted <= 1'b0;
        end
        else begin
            o_Resume_Req <= 1'b0;
            r_Was_In_Reset <= i_Core_In_Reset;
            r_Was_Halted   <= i_Halted;

            /* reset tracking */
            if (i_Core_In_Reset) begin
                r_Havereset <= 1'b1;
                if (r_Reset_Haltreq) r_Halt_After_Reset <= 1'b1;
            end
            if (i_Halted) r_Halt_After_Reset <= 1'b0;

            /* resume finishes when the hart leaves halt */
            if (r_Resume_Pending && !i_Halted) begin
                r_Resume_Pending <= 1'b0;
                r_Resumeack <= 1'b1;
            end

            /* ---------- DMI writes ---------- */
            if (i_DMI_Req && i_DMI_Op == 2'd2) begin
                case (i_DMI_Addr)
                    A_DATA0: if (r_Cmd_Go) begin if (r_Cmderr == 3'd0) r_Cmderr <= 3'd1; end
                             else r_Data0 <= i_DMI_Wdata;
                    A_DMCONTROL: begin
                        r_Haltreq  <= i_DMI_Wdata[31];
                        r_Ndmreset <= i_DMI_Wdata[1];
                        r_Hartsel  <= i_DMI_Wdata[25:16];
                        if (i_DMI_Wdata[28]) r_Havereset <= 1'b0;
                        if (i_DMI_Wdata[3]) r_Reset_Haltreq <= 1'b1;
                        else if (i_DMI_Wdata[2]) r_Reset_Haltreq <= 1'b0;
                        if (i_DMI_Wdata[30] && !i_DMI_Wdata[31] && i_DMI_Wdata[25:16] == 10'd0 && i_Halted) begin
                            o_Resume_Req     <= 1'b1;
                            r_Resume_Pending <= 1'b1;
                            r_Resumeack      <= 1'b0;
                        end
                    end
                    A_ABSTRACTCS: r_Cmderr <= r_Cmderr & ~i_DMI_Wdata[10:8];
                    A_COMMAND: begin
                        if (r_Cmd_Go) begin
                            if (r_Cmderr == 3'd0) r_Cmderr <= 3'd1;
                        end
                        else if (r_Cmderr == 3'd0) begin
                            if (i_DMI_Wdata[31:24] != 8'd0 || i_DMI_Wdata[18] ||
                                (i_DMI_Wdata[17] && i_DMI_Wdata[22:20] != 3'd2))
                                r_Cmderr <= 3'd2;                  /* not supported */
                            else if (!w_Halted)
                                r_Cmderr <= 3'd4;                  /* hart not halted */
                            else begin
                                r_Cmd_Go       <= 1'b1;
                                r_Cmd_Transfer <= i_DMI_Wdata[17];
                                r_Cmd_Write    <= i_DMI_Wdata[16];
                                r_Cmd_Postinc  <= i_DMI_Wdata[19];
                                o_Regno        <= i_DMI_Wdata[15:0];
                            end
                        end
                    end
                    A_SBCS: begin
                        r_Sb_Read_On_Addr <= i_DMI_Wdata[20];
                        r_Sb_Access       <= i_DMI_Wdata[19:17];
                        r_Sb_Autoinc      <= i_DMI_Wdata[16];
                        r_Sb_Read_On_Data <= i_DMI_Wdata[15];
                        r_Sb_Error        <= r_Sb_Error & ~i_DMI_Wdata[14:12];
                        if (i_DMI_Wdata[22]) r_Sb_Busy_Error <= 1'b0;
                    end
                    A_SBADDRESS0: if (r_Sb_Busy) r_Sb_Busy_Error <= 1'b1;
                                  else r_Sb_Addr <= i_DMI_Wdata;
                    A_SBDATA0:    if (r_Sb_Busy) r_Sb_Busy_Error <= 1'b1;
                                  else r_Sb_Data <= i_DMI_Wdata;
                    default: ;
                endcase
            end
            if (i_DMI_Req && i_DMI_Op == 2'd1 && i_DMI_Addr == A_SBDATA0 && r_Sb_Busy)
                r_Sb_Busy_Error <= 1'b1;

            /* ---------- abstract command, one clock ---------- */
            if (r_Cmd_Go) begin
                r_Cmd_Go <= 1'b0;
                if (r_Cmd_Transfer) begin
                    if (i_Reg_Err || !i_Halted) r_Cmderr <= 3'd3;
                    else if (!r_Cmd_Write) r_Data0 <= i_Reg_Rdata;
                end
                if (r_Cmd_Postinc) o_Regno <= o_Regno + 16'd1;
            end

            /* ---------- system bus access ---------- */
            if (t_Sb_Start) begin
                if (!w_Sb_Size_Ok) r_Sb_Error <= 3'd4;
                else if (!w_Sb_Align_Ok) r_Sb_Error <= 3'd3;
                else if (!w_Halted) r_Sb_Error <= 3'd7;
                else begin
                    r_Sb_Busy     <= 1'b1;
                    r_Sb_Is_Write <= t_Sb_Start_Write;
                    o_SB_Req      <= 1'b1;
                    o_SB_Write    <= t_Sb_Start_Write;
                    o_SB_Addr     <= w_Sb_A;
                    o_SB_BE       <= w_Sb_BE;
                    /* write data copied to every lane, o_SB_BE picks the bytes */
                    o_SB_Wdata    <= (r_Sb_Access == 3'd0) ? {4{i_DMI_Wdata[7:0]}} :
                                     (r_Sb_Access == 3'd1) ? {2{i_DMI_Wdata[15:0]}} : i_DMI_Wdata;
                end
            end
            if (o_SB_Req && (i_SB_Ready || i_SB_Err)) begin
                o_SB_Req  <= 1'b0;
                r_Sb_Busy <= 1'b0;
                if (i_SB_Err) r_Sb_Error <= 3'd2;
                else begin
                    if (!r_Sb_Is_Write) r_Sb_Data <= w_Sb_Rd;
                    if (r_Sb_Autoinc) r_Sb_Addr <= r_Sb_Addr + w_Sb_Step;
                end
            end
        end
    end

endmodule
