// REF_RV_OPERAND_MUX, the block as it was before the December 2026 refactor.
// Kept only as the golden model for the equivalence tests in tb/. Not part of the chip.
// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_OPERAND_MUX
// Picks the two ALU inputs. Combinational.
//
//   i_A_Sel  o_A                used by
//   0        rs1                ALU ops, loads, stores, JALR
//   1        PC                 AUIPC, JAL, branch target
//   2        zero               LUI
//   3        loaded data        AMO ALU step (A extension)
//
//   i_B_Sel  o_B
//   0        rs2                register-register ops, AMO
//   1        immediate          everything with an immediate
//
// i_PC must be the PC of the current instruction (o_Instr_PC from
// RV_INSTR_REG), not the PC register, which may already be PC + 4.

module REF_RV_OPERAND_MUX (
    input  [31:0] i_Rs1_Data,
    input  [31:0] i_PC,
    input  [31:0] i_Load_Data,
    input  [1:0]  i_A_Sel,
    input  [31:0] i_Rs2_Data,
    input  [31:0] i_Immediate,
    input         i_B_Sel,
    output reg [31:0] o_A,
    output [31:0] o_B
);
    /* A select codes, must match RV_DECODER */
    localparam c_A_RS1  = 2'd0;
    localparam c_A_PC   = 2'd1;
    localparam c_A_ZERO = 2'd2;
    localparam c_A_MDR  = 2'd3;

    always @(*) begin
        case (i_A_Sel)
            c_A_RS1:  o_A = i_Rs1_Data;
            c_A_PC:   o_A = i_PC;
            c_A_ZERO: o_A = 32'b0;
            default:  o_A = i_Load_Data;
        endcase
    end

    assign o_B = i_B_Sel ? i_Immediate : i_Rs2_Data;

endmodule
