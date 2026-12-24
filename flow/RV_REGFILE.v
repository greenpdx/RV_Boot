// RV_REGFILE
// 32 x 32 bit register file with the write back select (was RV_REGFILE
// and RV_WB_MUX) and the debugger port. From RV_System_Pipe's
// tools/gen_regfile.py, do not edit by hand.
// Two combinational read ports, one write port on the rising clock edge.
// x0 always reads 0 and is never written.
//
// Flip-flop version (gen_regfile.py flops), for the layout: the sub10
// 7 nm library keeps its latch (LATCH_X1) out of synthesis and has no
// timed clock gate, so the clock gated rtl/RV_REGFILE.v cannot be
// synthesized on it. Each of x1 to x31 is 32 flip-flops on the one clock
// with an enable (write and address match). Same behaviour as
// rtl/RV_REGFILE.v, the clock gated version, which simulation still uses.
//
// No reset. x1 to x31 hold what they held until software writes them,
// as RISC-V allows, and start up code must not read a register it has
// not written.
//
//   i_WB_Sel  value written to rd  used by
//   0         ALU result           ALU ops, LUI, AUIPC
//   1         load data            loads, LR, AMO (the old value)
//   2         PC + 4               JAL, JALR
//   3         CSR read data        CSR instructions
//   4         MUL result           MUL, MULH, MULHSU, MULHU
//   5         CRC result           Xicrc
//   6         SC result            0 when it stored, 1 when it failed
//   others    zero, free for new units
// To add a unit, add a port and one case line here (in the generator), a
// code in tools/rv_codes.py and the same code in the RV_DECODE table.
//
// Debugger  while i_Dbg_On is high (the core is halted) read port 1 and
// the write port belong to the debugger. i_Dbg_Reg picks the register,
// o_Rs1_Data is the read value, i_Dbg_Write writes i_Dbg_Wdata.
//
// o_Write_Data is the value going into rd this clock:
// the write back select, or the debugger data. For the retire trace, and
// for the pipeline core, which bypasses it to a read of the same register
// in the clock it is written.

module RV_REGFILE (
    input         i_Clk,
    input  [4:0]  i_Rs1,
    input  [4:0]  i_Rs2,
    input  [4:0]  i_Rd,
    input         i_Write_Enable,
    input  [3:0]  i_WB_Sel,
    input  [31:0] i_ALU_Result,
    input  [31:0] i_Load_Data,
    input  [31:0] i_PC_Plus_4,
    input  [31:0] i_CSR_Rdata,
    input  [31:0] i_MUL_Result,
    input  [31:0] i_CRC_Result,
    input  [31:0] i_SC_Result,
    input         i_Dbg_On,
    input  [4:0]  i_Dbg_Reg,
    input         i_Dbg_Write,
    input  [31:0] i_Dbg_Wdata,
    output [31:0] o_Rs1_Data,
    output [31:0] o_Rs2_Data,
    output [31:0] o_Write_Data
);
    // RV_CODES BEGIN WB
    /* Value written to rd */
    localparam [3:0] WB_ALU  = 4'd0;
    localparam [3:0] WB_MEM  = 4'd1;   // load, LR, AMO old value
    localparam [3:0] WB_PC4  = 4'd2;   // JAL and JALR
    localparam [3:0] WB_CSR  = 4'd3;
    localparam [3:0] WB_MUL  = 4'd4;
    localparam [3:0] WB_CRC  = 4'd5;
    localparam [3:0] WB_ATOM = 4'd6;   // SC result, 0 stored, 1 failed
    // RV_CODES END

    reg [31:0] t_WB;
    always @(*) begin
        case (i_WB_Sel)
            WB_ALU:  t_WB = i_ALU_Result;
            WB_MEM:  t_WB = i_Load_Data;
            WB_PC4:  t_WB = i_PC_Plus_4;
            WB_CSR:  t_WB = i_CSR_Rdata;
            WB_MUL:  t_WB = i_MUL_Result;
            WB_CRC:  t_WB = i_CRC_Result;
            WB_ATOM: t_WB = i_SC_Result;
            default: t_WB = 32'b0;
        endcase
    end

    wire [4:0]  w_Ra = i_Dbg_On ? i_Dbg_Reg   : i_Rs1;
    wire [4:0]  w_Wa = i_Dbg_On ? i_Dbg_Reg   : i_Rd;
    wire        w_We = i_Dbg_On ? i_Dbg_Write : i_Write_Enable;
    wire [31:0] w_Wd_In = i_Dbg_On ? i_Dbg_Wdata : t_WB;
    assign o_Write_Data = w_Wd_In;

    reg  [31:0] r_X1;
    reg  [31:0] r_X2;
    reg  [31:0] r_X3;
    reg  [31:0] r_X4;
    reg  [31:0] r_X5;
    reg  [31:0] r_X6;
    reg  [31:0] r_X7;
    reg  [31:0] r_X8;
    reg  [31:0] r_X9;
    reg  [31:0] r_X10;
    reg  [31:0] r_X11;
    reg  [31:0] r_X12;
    reg  [31:0] r_X13;
    reg  [31:0] r_X14;
    reg  [31:0] r_X15;
    reg  [31:0] r_X16;
    reg  [31:0] r_X17;
    reg  [31:0] r_X18;
    reg  [31:0] r_X19;
    reg  [31:0] r_X20;
    reg  [31:0] r_X21;
    reg  [31:0] r_X22;
    reg  [31:0] r_X23;
    reg  [31:0] r_X24;
    reg  [31:0] r_X25;
    reg  [31:0] r_X26;
    reg  [31:0] r_X27;
    reg  [31:0] r_X28;
    reg  [31:0] r_X29;
    reg  [31:0] r_X30;
    reg  [31:0] r_X31;

    always @(posedge i_Clk) if (w_We && w_Wa == 5'd1) r_X1 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd2) r_X2 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd3) r_X3 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd4) r_X4 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd5) r_X5 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd6) r_X6 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd7) r_X7 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd8) r_X8 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd9) r_X9 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd10) r_X10 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd11) r_X11 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd12) r_X12 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd13) r_X13 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd14) r_X14 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd15) r_X15 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd16) r_X16 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd17) r_X17 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd18) r_X18 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd19) r_X19 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd20) r_X20 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd21) r_X21 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd22) r_X22 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd23) r_X23 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd24) r_X24 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd25) r_X25 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd26) r_X26 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd27) r_X27 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd28) r_X28 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd29) r_X29 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd30) r_X30 <= w_Wd_In;
    always @(posedge i_Clk) if (w_We && w_Wa == 5'd31) r_X31 <= w_Wd_In;

    /* read port 1, AND-OR select, x0 has no term so it reads 0 */
    assign o_Rs1_Data =
        ({32{w_Ra == 5'd1}} & r_X1) |
        ({32{w_Ra == 5'd2}} & r_X2) |
        ({32{w_Ra == 5'd3}} & r_X3) |
        ({32{w_Ra == 5'd4}} & r_X4) |
        ({32{w_Ra == 5'd5}} & r_X5) |
        ({32{w_Ra == 5'd6}} & r_X6) |
        ({32{w_Ra == 5'd7}} & r_X7) |
        ({32{w_Ra == 5'd8}} & r_X8) |
        ({32{w_Ra == 5'd9}} & r_X9) |
        ({32{w_Ra == 5'd10}} & r_X10) |
        ({32{w_Ra == 5'd11}} & r_X11) |
        ({32{w_Ra == 5'd12}} & r_X12) |
        ({32{w_Ra == 5'd13}} & r_X13) |
        ({32{w_Ra == 5'd14}} & r_X14) |
        ({32{w_Ra == 5'd15}} & r_X15) |
        ({32{w_Ra == 5'd16}} & r_X16) |
        ({32{w_Ra == 5'd17}} & r_X17) |
        ({32{w_Ra == 5'd18}} & r_X18) |
        ({32{w_Ra == 5'd19}} & r_X19) |
        ({32{w_Ra == 5'd20}} & r_X20) |
        ({32{w_Ra == 5'd21}} & r_X21) |
        ({32{w_Ra == 5'd22}} & r_X22) |
        ({32{w_Ra == 5'd23}} & r_X23) |
        ({32{w_Ra == 5'd24}} & r_X24) |
        ({32{w_Ra == 5'd25}} & r_X25) |
        ({32{w_Ra == 5'd26}} & r_X26) |
        ({32{w_Ra == 5'd27}} & r_X27) |
        ({32{w_Ra == 5'd28}} & r_X28) |
        ({32{w_Ra == 5'd29}} & r_X29) |
        ({32{w_Ra == 5'd30}} & r_X30) |
        ({32{w_Ra == 5'd31}} & r_X31);

    /* read port 2, AND-OR select, x0 has no term so it reads 0 */
    assign o_Rs2_Data =
        ({32{i_Rs2 == 5'd1}} & r_X1) |
        ({32{i_Rs2 == 5'd2}} & r_X2) |
        ({32{i_Rs2 == 5'd3}} & r_X3) |
        ({32{i_Rs2 == 5'd4}} & r_X4) |
        ({32{i_Rs2 == 5'd5}} & r_X5) |
        ({32{i_Rs2 == 5'd6}} & r_X6) |
        ({32{i_Rs2 == 5'd7}} & r_X7) |
        ({32{i_Rs2 == 5'd8}} & r_X8) |
        ({32{i_Rs2 == 5'd9}} & r_X9) |
        ({32{i_Rs2 == 5'd10}} & r_X10) |
        ({32{i_Rs2 == 5'd11}} & r_X11) |
        ({32{i_Rs2 == 5'd12}} & r_X12) |
        ({32{i_Rs2 == 5'd13}} & r_X13) |
        ({32{i_Rs2 == 5'd14}} & r_X14) |
        ({32{i_Rs2 == 5'd15}} & r_X15) |
        ({32{i_Rs2 == 5'd16}} & r_X16) |
        ({32{i_Rs2 == 5'd17}} & r_X17) |
        ({32{i_Rs2 == 5'd18}} & r_X18) |
        ({32{i_Rs2 == 5'd19}} & r_X19) |
        ({32{i_Rs2 == 5'd20}} & r_X20) |
        ({32{i_Rs2 == 5'd21}} & r_X21) |
        ({32{i_Rs2 == 5'd22}} & r_X22) |
        ({32{i_Rs2 == 5'd23}} & r_X23) |
        ({32{i_Rs2 == 5'd24}} & r_X24) |
        ({32{i_Rs2 == 5'd25}} & r_X25) |
        ({32{i_Rs2 == 5'd26}} & r_X26) |
        ({32{i_Rs2 == 5'd27}} & r_X27) |
        ({32{i_Rs2 == 5'd28}} & r_X28) |
        ({32{i_Rs2 == 5'd29}} & r_X29) |
        ({32{i_Rs2 == 5'd30}} & r_X30) |
        ({32{i_Rs2 == 5'd31}} & r_X31);

endmodule
