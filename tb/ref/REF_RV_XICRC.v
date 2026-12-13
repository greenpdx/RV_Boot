// REF_RV_XICRC, the block as it was before the December 2026 refactor.
// Kept only as the golden model for the equivalence tests in tb/. Not part of the chip.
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
// P_BITS bits are done per clock: 1, 2, 4 or 8 (default 8, one byte).
//   clocks = data bits / P_BITS, so a byte takes 1 clock, a word 4.
// P_POLY lets other MSB-first CRC-16 polynomials use the same unit.
//
// Handshake as RV_IMUL. i_Start (one clock, RV_CONTROL_FSM o_CRC_Start)
// takes rs1, rs2 and funct3 and clears o_Done. o_Done is high from the
// clock after the last working clock and stays high with o_Result held
// until the next i_Start.

module REF_RV_XICRC #(
    parameter        P_BITS = 8,
    parameter [15:0] P_POLY = 16'h1021
) (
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
    reg [31:0] r_Stream;     /* data bits in the order they are fed, next bit at the top */
    reg [5:0]  r_Count;      /* working clocks left */
    reg        r_Done;

    /* clocks for 8, 16 or 32 bits */
    wire [5:0] w_Clocks = (i_Funct3 == 3'b010) ? (6'd32 / P_BITS) :
                          (i_Funct3 == 3'b001) ? (6'd16 / P_BITS) :
                                                 (6'd8  / P_BITS);

    /* one clock of work, P_BITS bits, worked out in a temporary */
    reg [15:0] t_CRC;
    reg        t_Fb;
    integer j;
    always @(*) begin
        t_CRC = r_CRC;
        for (j = 0; j < P_BITS; j = j + 1) begin
            t_Fb  = t_CRC[15] ^ r_Stream[31 - j];
            t_CRC = {t_CRC[14:0], 1'b0} ^ (t_Fb ? P_POLY : 16'h0000);
        end
    end

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_CRC    <= 16'h0000;
            r_Stream <= 32'b0;
            r_Count  <= 6'd0;
            r_Done   <= 1'b0;
        end
        else if (i_Start) begin
            r_CRC    <= i_A[15:0];
            r_Stream <= {i_B[7:0], i_B[15:8], i_B[23:16], i_B[31:24]};
            r_Count  <= w_Clocks;
            r_Done   <= 1'b0;
        end
        else if (r_Count != 6'd0) begin
            r_CRC    <= t_CRC;
            r_Stream <= r_Stream << P_BITS;
            r_Count  <= r_Count - 6'd1;
            r_Done   <= (r_Count == 6'd1);
        end
    end

    assign o_Result = {16'b0, r_CRC};
    assign o_Done   = r_Done;

endmodule
