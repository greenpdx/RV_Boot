// verilator lint_off UNSIGNED
// RV_IO_DECODE
// Splits the 64 KB IO region into 16 slots of 4 KB. Select line k is high
// for any address in slot k. Combinational, made by tools/gen_io_decode.py.
// RV_BUS decodes the region and drives i_IO_Sel, this block looks at the
// low 16 address bits.
//
//   i_Addr[15:12]  slot number, i_Addr[11:0] byte offset in the slot
//
// Each slot has a fixed size, the parameters P_SIZE0 to P_SIZE7 in bytes
// (0 to 4096). o_Hit is high when the offset is below the size of its
// slot. RV_BUS gives a bus error when it is low, so an empty slot (size
// 0), or an offset past the size, faults. A store that faults is never
// written. Defaults
//   slot 0 GPIO 40, slot 1 UART0 16, slot 2 UART1 16, slot 3 SPI 16,
//   slot 4 DMA 60, slots 5 to 7 0
// RV_SOC sets P_SIZE6 and P_SIZE7 to 16 for RV_IRQ_CTRL and RV_WDT; slot 5
// is free, its size 0, so it faults.
//
// Slots 8 to 15 go to the external IO port: o_Ext_Sel is high and the
// external device answers with i_Ext_Hit.
//
// Read data is the OR of i_Rdata0 to i_Rdata7 and i_Ext_Rdata, each gated
// by its select. An unused input can be tied to any value.
//
// o_Dev_Sel is the bus of all lines. o_Dev_Sel0 to o_Dev_Sel7 are the same
// lines one bit each, so a device can take either form.

module RV_IO_DECODE #(
    parameter [12:0] P_SIZE0 = 13'd40,
    parameter [12:0] P_SIZE1 = 13'd16,
    parameter [12:0] P_SIZE2 = 13'd16,
    parameter [12:0] P_SIZE3 = 13'd16,
    parameter [12:0] P_SIZE4 = 13'd60,
    parameter [12:0] P_SIZE5 = 13'd0,
    parameter [12:0] P_SIZE6 = 13'd0,
    parameter [12:0] P_SIZE7 = 13'd0
) (
    input         i_IO_Sel,
    input  [15:0] i_Addr,
    input  [31:0] i_Rdata0,
    input  [31:0] i_Rdata1,
    input  [31:0] i_Rdata2,
    input  [31:0] i_Rdata3,
    input  [31:0] i_Rdata4,
    input  [31:0] i_Rdata5,
    input  [31:0] i_Rdata6,
    input  [31:0] i_Rdata7,
    input  [31:0] i_Ext_Rdata,
    input         i_Ext_Hit,
    output [7:0]  o_Dev_Sel,
    output        o_Dev_Sel0,
    output        o_Dev_Sel1,
    output        o_Dev_Sel2,
    output        o_Dev_Sel3,
    output        o_Dev_Sel4,
    output        o_Dev_Sel5,
    output        o_Dev_Sel6,
    output        o_Dev_Sel7,
    output        o_Ext_Sel,
    output [31:0] o_Rdata,
    output        o_Hit
);
    wire [3:0]  w_Slot = i_Addr[15:12];
    wire [12:0] w_Off  = {1'b0, i_Addr[11:0]};
    wire w_S0 = i_IO_Sel & (w_Slot == 4'd0);
    wire w_S1 = i_IO_Sel & (w_Slot == 4'd1);
    wire w_S2 = i_IO_Sel & (w_Slot == 4'd2);
    wire w_S3 = i_IO_Sel & (w_Slot == 4'd3);
    wire w_S4 = i_IO_Sel & (w_Slot == 4'd4);
    wire w_S5 = i_IO_Sel & (w_Slot == 4'd5);
    wire w_S6 = i_IO_Sel & (w_Slot == 4'd6);
    wire w_S7 = i_IO_Sel & (w_Slot == 4'd7);
    assign o_Dev_Sel = {w_S7, w_S6, w_S5, w_S4, w_S3, w_S2, w_S1, w_S0};
    assign o_Dev_Sel0 = w_S0;
    assign o_Dev_Sel1 = w_S1;
    assign o_Dev_Sel2 = w_S2;
    assign o_Dev_Sel3 = w_S3;
    assign o_Dev_Sel4 = w_S4;
    assign o_Dev_Sel5 = w_S5;
    assign o_Dev_Sel6 = w_S6;
    assign o_Dev_Sel7 = w_S7;
    assign o_Ext_Sel = i_IO_Sel & (w_Slot >= 4'd8);
    assign o_Hit = (w_S0 & (w_Off < P_SIZE0)) |
                   (w_S1 & (w_Off < P_SIZE1)) |
                   (w_S2 & (w_Off < P_SIZE2)) |
                   (w_S3 & (w_Off < P_SIZE3)) |
                   (w_S4 & (w_Off < P_SIZE4)) |
                   (w_S5 & (w_Off < P_SIZE5)) |
                   (w_S6 & (w_Off < P_SIZE6)) |
                   (w_S7 & (w_Off < P_SIZE7)) |
                   (o_Ext_Sel & i_Ext_Hit);
    assign o_Rdata = (w_S0 ? i_Rdata0 : 32'b0) |
                     (w_S1 ? i_Rdata1 : 32'b0) |
                     (w_S2 ? i_Rdata2 : 32'b0) |
                     (w_S3 ? i_Rdata3 : 32'b0) |
                     (w_S4 ? i_Rdata4 : 32'b0) |
                     (w_S5 ? i_Rdata5 : 32'b0) |
                     (w_S6 ? i_Rdata6 : 32'b0) |
                     (w_S7 ? i_Rdata7 : 32'b0) |
                     (o_Ext_Sel ? i_Ext_Rdata : 32'b0);
endmodule
