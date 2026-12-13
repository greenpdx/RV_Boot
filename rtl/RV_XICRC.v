// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_XICRC
// CRC-16/CCITT-FALSE unit for the Xicrc instruction.
//   poly 0x1021, init 0xFFFF (software loads it), no reflection,
//   final XOR 0. Check: "123456789" gives 0x29B1.
//
// crc rd, rs1, rs2    rd = CRC in rs1[15:0] updated with data in rs2
//
//   i_Funct3  data
//   000       1 byte   rs2[7:0]
//   001       2 bytes  rs2[7:0] then rs2[15:8]
//   010       4 bytes  rs2[7:0], [15:8], [23:16], [31:24]
//   other     treated as 1 byte, the decoder traps them anyway
//
// Bytes go low byte first, which is memory order after lw or lhu, and
// each byte MSB first, as CCITT-FALSE wants. o_Result is the new CRC,
// zero extended. Software keeps the running CRC in a register:
//     li   a0, 0xFFFF
//     crc  a0, a0, t0      for each byte, half or word in t0
//
// One byte is done per clock with RV_CRC16_BYTE, the same CRC step the
// DMA uses, so a byte takes 1 working clock and a word 4.
//
// Handshake as RV_IMUL. i_Start (one clock, RV_CONTROL_FSM o_CRC_Start)
// takes rs1, rs2 and funct3 and clears o_Done. o_Done is high from the
// clock after the last working clock and stays high with o_Result held
// until the next i_Start.

module RV_XICRC (
    input         i_Clk,
    input         i_Rst,
    input         i_Start,
    input  [31:0] i_A,
    input  [31:0] i_B,
    input  [2:0]  i_Funct3,
    output [31:0] o_Result,
    output        o_Done
);
    reg [15:0] r_CRC;
    reg [23:0] r_Data;       /* bytes still to do, next one at the bottom */
    reg [7:0]  r_Byte;       /* the byte for this clock */
    reg [2:0]  r_Count;      /* working clocks left */
    reg        r_Done;

    wire [2:0]  w_Bytes = (i_Funct3 == 3'b010) ? 3'd4 : (i_Funct3 == 3'b001) ? 3'd2 : 3'd1;
    wire [15:0] w_Next;

    RV_CRC16_BYTE u_step (.i_Crc(r_CRC), .i_Byte(r_Byte), .o_Crc(w_Next));

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_CRC   <= 16'h0000;
            r_Data  <= 24'b0;
            r_Byte  <= 8'b0;
            r_Count <= 3'd0;
            r_Done  <= 1'b0;
        end
        else if (i_Start) begin
            r_CRC   <= i_A[15:0];
            r_Byte  <= i_B[7:0];
            r_Data  <= i_B[31:8];
            r_Count <= w_Bytes;
            r_Done  <= 1'b0;
        end
        else if (r_Count != 3'd0) begin
            r_CRC   <= w_Next;
            r_Byte  <= r_Data[7:0];
            r_Data  <= {8'b0, r_Data[23:8]};
            r_Count <= r_Count - 3'd1;
            r_Done  <= (r_Count == 3'd1);
        end
    end

    assign o_Result = {16'b0, r_CRC};
    assign o_Done   = r_Done;
endmodule
