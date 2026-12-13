// REF_RV_IMM_GEN, the block as it was before the December 2026 refactor.
// Kept only as the golden model for the equivalence tests in tb/. Not part of the chip.
// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_IMM_GEN
// Builds the 32-bit sign-extended immediate for every RV32I format,
// plus the zero-extended zimm used by CSRRWI, CSRRSI and CSRRCI.
// The format is chosen by i_Imm_Sel from RV_DECODER, so this block
// never needs to change when instructions are added. Combinational.
//
//   I  (0)  OP-IMM, LOAD, JALR       imm[11:0]  = instr[31:20]
//   S  (1)  STORE                    imm[11:0]  = instr[31:25], instr[11:7]
//   B  (2)  BRANCH                   imm[12:1]  = instr[31], instr[7], instr[30:25], instr[11:8]
//   U  (3)  LUI, AUIPC               imm[31:12] = instr[31:12]
//   J  (4)  JAL                      imm[20:1]  = instr[31], instr[19:12], instr[20], instr[30:21]
//   Z  (5)  AMO, LR, SC              zero, the address is rs1 with no offset
//   6, 7    free, give I
//   zimm    CSR immediate forms      zimm[4:0]  = instr[19:15]

module REF_RV_IMM_GEN (
    input  [31:0] i_Instruction,
    input  [2:0]  i_Imm_Sel,
    output reg [31:0] o_Immediate,
    output [31:0] o_Zimm
);
    /* Immediate formats, must match RV_DECODER */
    localparam c_IMM_I = 3'd0;
    localparam c_IMM_S = 3'd1;
    localparam c_IMM_B = 3'd2;
    localparam c_IMM_U = 3'd3;
    localparam c_IMM_J = 3'd4;
    localparam c_IMM_Z = 3'd5;

    wire w_Sign = i_Instruction[31];

    /* Each format, already sign-extended to 32 bits */
    wire [31:0] w_I_Imm = {{20{w_Sign}}, i_Instruction[31:20]};
    wire [31:0] w_S_Imm = {{20{w_Sign}}, i_Instruction[31:25], i_Instruction[11:7]};
    wire [31:0] w_B_Imm = {{19{w_Sign}}, i_Instruction[31], i_Instruction[7],
                           i_Instruction[30:25], i_Instruction[11:8], 1'b0};
    wire [31:0] w_U_Imm = {i_Instruction[31:12], 12'b0};
    wire [31:0] w_J_Imm = {{11{w_Sign}}, i_Instruction[31], i_Instruction[19:12],
                           i_Instruction[20], i_Instruction[30:21], 1'b0};

    always @(*) begin
        case (i_Imm_Sel)
            c_IMM_S: o_Immediate = w_S_Imm;
            c_IMM_B: o_Immediate = w_B_Imm;
            c_IMM_U: o_Immediate = w_U_Imm;
            c_IMM_J: o_Immediate = w_J_Imm;
            c_IMM_Z: o_Immediate = 32'b0;
            default: o_Immediate = w_I_Imm;
        endcase
    end

    /* CSR immediate, the rs1 field zero-extended */
    assign o_Zimm = {27'b0, i_Instruction[19:15]};

endmodule
