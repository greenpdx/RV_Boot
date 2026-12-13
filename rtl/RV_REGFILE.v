// RV_REGFILE
// 32 x 32 bit register file with the write back select (was RV_REGFILE
// and RV_WB_MUX) and the debugger port. Made by tools/gen_regfile.py, do
// not edit by hand.
// Two combinational read ports, one write port on the rising clock edge.
// x0 always reads 0 and is never written.
//
// Clock gating. Each of x1 to x31 is 32 plain flip-flops on its own clock
// from an RV_CLK_GATE. The gate lets the clock edge through only when that
// register is written, so the flops need no enable mux. The enable
// (write and address match) only has to be ready before the rising edge.
// The write data goes through RV_LATCH32, which closes on the rising edge,
// so it holds still for half a period after it. The gated clocks come a
// little late, and this keeps them clear of the next write data (hold).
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
// o_Write_Data is the value going into rd this clock, before the latch:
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

    /* write data latch, closed while the clock is high, so the data at the
       flops holds for half a period after the edge */
    wire [31:0] w_Wd;
    RV_LATCH32 u_wd (.i_Clk(i_Clk), .i_D(w_Wd_In), .o_Q(w_Wd));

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

    wire w_Gclk1;
    RV_CLK_GATE u_g1 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd1)), .o_Gclk(w_Gclk1));
    always @(posedge w_Gclk1) r_X1 <= w_Wd;

    wire w_Gclk2;
    RV_CLK_GATE u_g2 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd2)), .o_Gclk(w_Gclk2));
    always @(posedge w_Gclk2) r_X2 <= w_Wd;

    wire w_Gclk3;
    RV_CLK_GATE u_g3 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd3)), .o_Gclk(w_Gclk3));
    always @(posedge w_Gclk3) r_X3 <= w_Wd;

    wire w_Gclk4;
    RV_CLK_GATE u_g4 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd4)), .o_Gclk(w_Gclk4));
    always @(posedge w_Gclk4) r_X4 <= w_Wd;

    wire w_Gclk5;
    RV_CLK_GATE u_g5 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd5)), .o_Gclk(w_Gclk5));
    always @(posedge w_Gclk5) r_X5 <= w_Wd;

    wire w_Gclk6;
    RV_CLK_GATE u_g6 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd6)), .o_Gclk(w_Gclk6));
    always @(posedge w_Gclk6) r_X6 <= w_Wd;

    wire w_Gclk7;
    RV_CLK_GATE u_g7 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd7)), .o_Gclk(w_Gclk7));
    always @(posedge w_Gclk7) r_X7 <= w_Wd;

    wire w_Gclk8;
    RV_CLK_GATE u_g8 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd8)), .o_Gclk(w_Gclk8));
    always @(posedge w_Gclk8) r_X8 <= w_Wd;

    wire w_Gclk9;
    RV_CLK_GATE u_g9 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd9)), .o_Gclk(w_Gclk9));
    always @(posedge w_Gclk9) r_X9 <= w_Wd;

    wire w_Gclk10;
    RV_CLK_GATE u_g10 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd10)), .o_Gclk(w_Gclk10));
    always @(posedge w_Gclk10) r_X10 <= w_Wd;

    wire w_Gclk11;
    RV_CLK_GATE u_g11 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd11)), .o_Gclk(w_Gclk11));
    always @(posedge w_Gclk11) r_X11 <= w_Wd;

    wire w_Gclk12;
    RV_CLK_GATE u_g12 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd12)), .o_Gclk(w_Gclk12));
    always @(posedge w_Gclk12) r_X12 <= w_Wd;

    wire w_Gclk13;
    RV_CLK_GATE u_g13 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd13)), .o_Gclk(w_Gclk13));
    always @(posedge w_Gclk13) r_X13 <= w_Wd;

    wire w_Gclk14;
    RV_CLK_GATE u_g14 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd14)), .o_Gclk(w_Gclk14));
    always @(posedge w_Gclk14) r_X14 <= w_Wd;

    wire w_Gclk15;
    RV_CLK_GATE u_g15 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd15)), .o_Gclk(w_Gclk15));
    always @(posedge w_Gclk15) r_X15 <= w_Wd;

    wire w_Gclk16;
    RV_CLK_GATE u_g16 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd16)), .o_Gclk(w_Gclk16));
    always @(posedge w_Gclk16) r_X16 <= w_Wd;

    wire w_Gclk17;
    RV_CLK_GATE u_g17 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd17)), .o_Gclk(w_Gclk17));
    always @(posedge w_Gclk17) r_X17 <= w_Wd;

    wire w_Gclk18;
    RV_CLK_GATE u_g18 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd18)), .o_Gclk(w_Gclk18));
    always @(posedge w_Gclk18) r_X18 <= w_Wd;

    wire w_Gclk19;
    RV_CLK_GATE u_g19 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd19)), .o_Gclk(w_Gclk19));
    always @(posedge w_Gclk19) r_X19 <= w_Wd;

    wire w_Gclk20;
    RV_CLK_GATE u_g20 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd20)), .o_Gclk(w_Gclk20));
    always @(posedge w_Gclk20) r_X20 <= w_Wd;

    wire w_Gclk21;
    RV_CLK_GATE u_g21 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd21)), .o_Gclk(w_Gclk21));
    always @(posedge w_Gclk21) r_X21 <= w_Wd;

    wire w_Gclk22;
    RV_CLK_GATE u_g22 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd22)), .o_Gclk(w_Gclk22));
    always @(posedge w_Gclk22) r_X22 <= w_Wd;

    wire w_Gclk23;
    RV_CLK_GATE u_g23 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd23)), .o_Gclk(w_Gclk23));
    always @(posedge w_Gclk23) r_X23 <= w_Wd;

    wire w_Gclk24;
    RV_CLK_GATE u_g24 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd24)), .o_Gclk(w_Gclk24));
    always @(posedge w_Gclk24) r_X24 <= w_Wd;

    wire w_Gclk25;
    RV_CLK_GATE u_g25 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd25)), .o_Gclk(w_Gclk25));
    always @(posedge w_Gclk25) r_X25 <= w_Wd;

    wire w_Gclk26;
    RV_CLK_GATE u_g26 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd26)), .o_Gclk(w_Gclk26));
    always @(posedge w_Gclk26) r_X26 <= w_Wd;

    wire w_Gclk27;
    RV_CLK_GATE u_g27 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd27)), .o_Gclk(w_Gclk27));
    always @(posedge w_Gclk27) r_X27 <= w_Wd;

    wire w_Gclk28;
    RV_CLK_GATE u_g28 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd28)), .o_Gclk(w_Gclk28));
    always @(posedge w_Gclk28) r_X28 <= w_Wd;

    wire w_Gclk29;
    RV_CLK_GATE u_g29 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd29)), .o_Gclk(w_Gclk29));
    always @(posedge w_Gclk29) r_X29 <= w_Wd;

    wire w_Gclk30;
    RV_CLK_GATE u_g30 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd30)), .o_Gclk(w_Gclk30));
    always @(posedge w_Gclk30) r_X30 <= w_Wd;

    wire w_Gclk31;
    RV_CLK_GATE u_g31 (.i_Clk(i_Clk), .i_En(w_We & (w_Wa == 5'd31)), .o_Gclk(w_Gclk31));
    always @(posedge w_Gclk31) r_X31 <= w_Wd;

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
