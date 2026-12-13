// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_IMUL
// Zmmul multiplier, radix-4 Booth, P_DIGITS Booth digits per clock.
//
//   i_Funct3  op       o_Result
//   000       MUL      product bits 31:0
//   001       MULH     bits 63:32, rs1 signed,   rs2 signed
//   010       MULHSU   bits 63:32, rs1 signed,   rs2 unsigned
//   011       MULHU    bits 63:32, rs1 unsigned, rs2 unsigned
//
// Both operands are extended to 33 bits, sign or zero by the op, so one
// signed datapath covers all four. The multiplier is sign extended to
// 36 bits, 18 Booth digits, each one of -2, -1, 0, +1, +2 times the
// multiplicand.
//
// Each clock adds P_DIGITS digits to the upper part of the accumulator
// and shifts the whole accumulator right by 2 x P_DIGITS bits, so the
// finished low bits move down into r_Lo.
//
//   P_DIGITS  1   2   3   6   9   18
//   clocks    18  9   6   3   2   1      (default 2, 9 clocks)
//
// Handshake  i_Start (one clock, from RV_CONTROL_FSM o_MUL_Start) takes
// the operands and op and clears o_Done. Then come the working clocks
// (9 by default), o_Done is high from the clock after the last one and
// stays high with o_Result held until the next i_Start. With the FSM
// that is fetch 1, EXEC 1, WAIT_MUL 10, so 12 clocks for a MUL.

module RV_IMUL #(
    parameter P_DIGITS = 2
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
    localparam c_SHIFT  = 2 * P_DIGITS;            /* bits finished per clock */
    localparam c_CYCLES = 18 / P_DIGITS;
    localparam c_W      = 40 + c_SHIFT;            /* upper accumulator width, with headroom */

    wire w_A_Signed = (i_Funct3[1:0] == 2'b01) | (i_Funct3[1:0] == 2'b10);
    wire w_B_Signed = (i_Funct3[1:0] == 2'b01);

    reg signed [c_W-1:0] r_Hi;
    reg        [35:0]    r_Lo;
    reg signed [c_W-1:0] r_Mcand;                   /* multiplicand, sign extended */
    reg        [36:0]    r_Mplier;                  /* multiplier and the Booth guard bit 0 */
    reg        [4:0]     r_Count;
    reg        [1:0]     r_Op;
    reg                  r_Done;

    /* one clock of work, worked out in temporaries */
    reg signed [c_W-1:0] t_Sum;
    reg signed [c_W-1:0] t_PP;
    reg        [2:0]     t_Bits;
    integer j;
    always @(*) begin
        t_Sum = r_Hi;
        for (j = 0; j < P_DIGITS; j = j + 1) begin
            t_Bits = r_Mplier[2*j +: 3];
            case (t_Bits)
                3'b001, 3'b010: t_PP =  r_Mcand;
                3'b011:         t_PP =  r_Mcand <<< 1;
                3'b100:         t_PP = -(r_Mcand <<< 1);
                3'b101, 3'b110: t_PP = -r_Mcand;
                default:        t_PP =  {c_W{1'b0}};
            endcase
            t_Sum = t_Sum + (t_PP <<< (2 * j));
        end
    end

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Hi     <= {c_W{1'b0}};
            r_Lo     <= 36'b0;
            r_Mcand  <= {c_W{1'b0}};
            r_Mplier <= 37'b0;
            r_Count  <= 5'd0;
            r_Op     <= 2'd0;
            r_Done   <= 1'b0;
        end
        else if (i_Start) begin
            r_Hi     <= {c_W{1'b0}};
            r_Lo     <= 36'b0;
            r_Mcand  <= {{(c_W-32){w_A_Signed & i_A[31]}}, i_A};
            r_Mplier <= {{4{w_B_Signed & i_B[31]}}, i_B, 1'b0};
            r_Count  <= c_CYCLES;
            r_Op     <= i_Funct3[1:0];
            r_Done   <= 1'b0;
        end
        else if (r_Count != 5'd0) begin
            r_Lo     <= {t_Sum[c_SHIFT-1:0], r_Lo[35:c_SHIFT]};
            r_Hi     <= t_Sum >>> c_SHIFT;
            r_Mplier <= {{c_SHIFT{r_Mplier[36]}}, r_Mplier[36:c_SHIFT]};
            r_Count  <= r_Count - 5'd1;
            r_Done   <= (r_Count == 5'd1);
        end
    end

    /* product bits 63:0 are {r_Hi, r_Lo}[63:0] */
    wire [63:0] w_Product = {r_Hi[27:0], r_Lo};
    assign o_Result = (r_Op == 2'b00) ? w_Product[31:0] : w_Product[63:32];
    assign o_Done   = r_Done;

endmodule
