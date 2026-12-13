// REF_RV_CSR_MUX, the block as it was before the December 2026 refactor.
// Kept only as the golden model for the equivalence tests in tb/. Not part of the chip.
// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_CSR_MUX
// Prepares the CSR instruction fields for RV_CSR_FILE. Combinational.
//
//   o_CSR_Addr      instruction bits 31:20, the CSR number
//   o_CSR_Op        funct3 bits 1:0, 01 write, 10 set, 11 clear
//   o_CSR_Src_Zero  the rs1 field is 0, so CSRRS and CSRRC do not write
//   o_CSR_Wdata     rs1 data, or zimm when i_CSR_Imm is high

module REF_RV_CSR_MUX (
    input  [31:0] i_Instruction,
    input  [31:0] i_Rs1_Data,
    input  [31:0] i_Zimm,
    input         i_CSR_Imm,
    output [11:0] o_CSR_Addr,
    output [1:0]  o_CSR_Op,
    output        o_CSR_Src_Zero,
    output [31:0] o_CSR_Wdata
);
    assign o_CSR_Addr     = i_Instruction[31:20];
    assign o_CSR_Op       = i_Instruction[13:12];
    assign o_CSR_Src_Zero = (i_Instruction[19:15] == 5'd0);
    assign o_CSR_Wdata    = i_CSR_Imm ? i_Zimm : i_Rs1_Data;

endmodule
