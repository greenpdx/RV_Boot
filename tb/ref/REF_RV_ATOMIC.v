// REF_RV_ATOMIC, the block as it was before the December 2026 refactor.
// Kept only as the golden model for the equivalence tests in tb/. Not part of the chip.
// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_ATOMIC
// Reservation for LR.W and SC.W (A extension), one hart.
// The AMO math (swap, add, xor, and, or, min, max, minu, maxu) runs in
// RV_ALU on the loaded word and rs2, RV_CONTROL_FSM does the read and the
// write with nothing in between, so every AMO is atomic on this core.
//
//   i_LR_Set    one clock at the end of LR.W, keep i_Addr (word, bits
//               31:2) and mark the reservation valid
//   i_SC_Done   one clock at the end of SC.W, the reservation ends,
//               whether the store happened or not
//   i_Clear     trap entry, MRET or debug halt, the reservation ends
//   o_SC_Ok     the reservation is valid and covers i_Addr, so SC.W
//               may store
//   o_SC_Result value for rd of SC.W, 0 when it stores, 1 when it fails
//
// A new LR.W replaces the old reservation. Stores by this hart do not end
// it (the spec allows that for one hart). A debugger write can only
// happen while halted, and halting clears it.

module REF_RV_ATOMIC (
    input         i_Clk,
    input         i_Rst,
    input  [31:0] i_Addr,
    input         i_LR_Set,
    input         i_SC_Done,
    input         i_Clear,
    output        o_SC_Ok,
    output [31:0] o_SC_Result
);
    reg        r_Valid;
    reg [29:0] r_Addr;

    assign o_SC_Ok     = r_Valid && (r_Addr == i_Addr[31:2]);
    assign o_SC_Result = {31'b0, ~o_SC_Ok};

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Valid <= 1'b0;
            r_Addr  <= 30'b0;
        end
        else if (i_Clear || i_SC_Done) begin
            r_Valid <= 1'b0;
        end
        else if (i_LR_Set) begin
            r_Valid <= 1'b1;
            r_Addr  <= i_Addr[31:2];
        end
    end

endmodule
