// verilator lint_off UNUSED
// RV_SRAM
// 2 KB word RAM with byte enables: one sub10 7 nm SRAM macro,
// sub10_7nm_sram_1rw1r_512x32n (512 words x 32 bits, two ports).
//
// A read on one rising edge gives o_Rdata at the next rising edge. Data
// after a write, or a clock with i_Sel low, is not defined.
//
//   i_Addr[10:2]  the word. The other address bits are ignored: RV_BUS
//                 decodes the window, and the RAM holds whole words.
//
// Port 1 (i_Sel1, i_Addr1, o_Rdata1) is the read only port of the macro,
// with the same timing as port 0. The pipeline core fetches through it.
// A port 1 read of the word port 0 writes in the same clock is not
// defined. Tie i_Sel1 low to leave it unused.
//
// Simulation uses models/sub10_7nm_sram_1rw1r_512x32n.v; LibreLane uses
// the real macro from the PDK and needs it listed in the config.

module RV_SRAM (
    input         i_Clk,
    input         i_Sel,
    input         i_Write,
    input  [3:0]  i_Byte_Enable,
    input  [31:0] i_Addr,
    input  [31:0] i_Wdata,
    output [31:0] o_Rdata,
    input         i_Sel1,
    input  [31:0] i_Addr1,
    output [31:0] o_Rdata1
);
    sub10_7nm_sram_1rw1r_512x32n u_m (
        .CLK(i_Clk),
        .EN0(i_Sel), .WE0(i_Write), .WM0(i_Byte_Enable), .A0(i_Addr[10:2]),
        .DIN0(i_Wdata), .DOUT0(o_Rdata),
        .EN1(i_Sel1), .A1(i_Addr1[10:2]), .DOUT1(o_Rdata1)
    );
endmodule
