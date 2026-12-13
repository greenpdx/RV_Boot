// verilator lint_off LATCH
// RV_CLK_GATE
// Clock gate, the model of the sky130 cell sky130_fd_sc_hd__dlclkp_1.
// A latch holds i_En while i_Clk is low, and o_Gclk is i_Clk AND that
// latch. So o_Gclk only pulses in a clock where i_En was high before the
// rising edge, and a change of i_En while i_Clk is high can never make a
// short pulse.
// This file is for simulation. tools/mk_layout.py puts a version that
// uses the real cell in layout/RV_CHIP/src.

module RV_CLK_GATE (
    input  i_Clk,
    input  i_En,
    output o_Gclk
);
    reg r_En;
    always @(*) begin
        if (!i_Clk) r_En = i_En;
    end
    assign o_Gclk = i_Clk & r_En;
endmodule
