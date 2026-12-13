// REF_RV_BRANCH_CMP, the block as it was before the December 2026 refactor.
// Kept only as the golden model for the equivalence tests in tb/. Not part of the chip.
// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_BRANCH_CMP
// Decides if a branch is taken. Combinational.
// One 33-bit subtractor serves both signed and unsigned compares.
//
//   funct3  instr  taken when
//   000     beq    rs1 == rs2
//   001     bne    rs1 != rs2
//   100     blt    rs1 <  rs2  signed
//   101     bge    rs1 >= rs2  signed
//   110     bltu   rs1 <  rs2  unsigned
//   111     bgeu   rs1 >= rs2  unsigned
//   010 011        never (illegal, the decoder traps these)
//
// funct3[2] picks less-than over equal, funct3[1] picks unsigned,
// funct3[0] inverts the answer.

module REF_RV_BRANCH_CMP (
    input  [31:0] i_Rs1_Data,
    input  [31:0] i_Rs2_Data,
    input  [2:0]  i_Funct3,
    output        o_Taken
);
    /* Extend by one bit, sign for signed, zero for unsigned */
    wire        w_Unsigned = i_Funct3[1];
    wire [32:0] w_A = {~w_Unsigned & i_Rs1_Data[31], i_Rs1_Data};
    wire [32:0] w_B = {~w_Unsigned & i_Rs2_Data[31], i_Rs2_Data};
    wire [32:0] w_Diff = w_A - w_B;

    wire w_Equal = (i_Rs1_Data == i_Rs2_Data);
    wire w_Less  = w_Diff[32];                 // sign of the 33-bit difference

    wire w_Base  = i_Funct3[2] ? w_Less : w_Equal;
    wire w_Valid = i_Funct3[2] | ~i_Funct3[1]; // 010 and 011 are not branches

    assign o_Taken = w_Valid & (w_Base ^ i_Funct3[0]);

endmodule
