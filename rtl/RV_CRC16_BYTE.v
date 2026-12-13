// RV_CRC16_BYTE
// CRC-16/CCITT-FALSE (poly 0x1021, MSB first) of one byte, combinational.
// o_Crc is i_Crc after the 8 bits of i_Byte, high bit first. Start a new
// CRC from 0xFFFF. The same CRC as RV_XICRC and the flash image check.

module RV_CRC16_BYTE (
    input  [15:0] i_Crc,
    input  [7:0]  i_Byte,
    output [15:0] o_Crc
);
    wire [15:0] w_C0 = i_Crc;
    wire [15:0] w_C1 = {w_C0[14:0], 1'b0} ^ ((w_C0[15] ^ i_Byte[7]) ? 16'h1021 : 16'h0000);
    wire [15:0] w_C2 = {w_C1[14:0], 1'b0} ^ ((w_C1[15] ^ i_Byte[6]) ? 16'h1021 : 16'h0000);
    wire [15:0] w_C3 = {w_C2[14:0], 1'b0} ^ ((w_C2[15] ^ i_Byte[5]) ? 16'h1021 : 16'h0000);
    wire [15:0] w_C4 = {w_C3[14:0], 1'b0} ^ ((w_C3[15] ^ i_Byte[4]) ? 16'h1021 : 16'h0000);
    wire [15:0] w_C5 = {w_C4[14:0], 1'b0} ^ ((w_C4[15] ^ i_Byte[3]) ? 16'h1021 : 16'h0000);
    wire [15:0] w_C6 = {w_C5[14:0], 1'b0} ^ ((w_C5[15] ^ i_Byte[2]) ? 16'h1021 : 16'h0000);
    wire [15:0] w_C7 = {w_C6[14:0], 1'b0} ^ ((w_C6[15] ^ i_Byte[1]) ? 16'h1021 : 16'h0000);
    wire [15:0] w_C8 = {w_C7[14:0], 1'b0} ^ ((w_C7[15] ^ i_Byte[0]) ? 16'h1021 : 16'h0000);
    assign o_Crc = w_C8;
endmodule
