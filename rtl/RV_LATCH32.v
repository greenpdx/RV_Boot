// verilator lint_off LATCH
// RV_LATCH32
// 32 bit latch, open while i_Clk is low, closed while i_Clk is high. The
// model of 32 sky130_fd_sc_hd__dlxtn_1 cells.
// RV_REGFILE puts it on the write data. The latch closes on the rising
// edge, so the data at the register flops can not change until the clock
// falls again, half a period later. The gated register clocks come a
// little after the edge, and this gives them a hold margin of half a
// period instead of the gate delay.
// This file is for simulation. tools/mk_layout.py puts a version that
// uses the real cells in layout/RV_CHIP/src.

module RV_LATCH32 (
    input         i_Clk,
    input  [31:0] i_D,
    output [31:0] o_Q
);
    reg [31:0] r_Q;
    always @(*) begin
        if (!i_Clk) r_Q = i_D;
    end
    assign o_Q = r_Q;
endmodule
