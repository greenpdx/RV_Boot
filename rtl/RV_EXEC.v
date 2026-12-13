// RV_EXEC
// Execute stage (was RV_OPERAND_MUX, RV_ALU, RV_BRANCH_CMP and the data
// part of RV_CSR_MUX). Combinational.
//
//   i_A_Sel  ALU input A        used by
//   0        rs1                ALU ops, load and store address, JALR
//   1        PC                 AUIPC, JAL, branch target
//   2        zero               LUI
//   3        loaded data        the AMO step
//   i_B_Sel  ALU input B
//   0        rs2                register ops, AMO
//   1        immediate          everything with an immediate
//
//   o_Result        RV_ALU result. Also the jump and branch target and the
//                   load and store address (RV_MEM keeps it in a register)
//   o_Target_1      bit 1 of A + B from a 2 bit adder of its own. For a
//                   jump or branch the ALU adds, so this is bit 1 of the
//                   target, which RV_TRAP checks for a misaligned jump.
//                   It keeps the whole ALU off the trap decision path.
//   o_Branch_Taken  branch condition on rs1 and rs2, by funct3
//                     000 beq  001 bne  100 blt  101 bge  110 bltu  111 bgeu
//                     010 and 011 never (the decoder traps them)
//                   It has its own 33 bit subtract, because the ALU works
//                   out the branch target in the same clock.
//   o_CSR_Wdata     CSR write data, rs1 or zimm

module RV_EXEC (
    input  [31:0] i_Rs1_Data,
    input  [31:0] i_Rs2_Data,
    input  [31:0] i_PC,
    input  [31:0] i_Load_Data,
    input  [31:0] i_Immediate,
    input  [31:0] i_Zimm,
    input  [1:0]  i_A_Sel,
    input         i_B_Sel,
    input  [5:0]  i_ALU_Op,
    input  [2:0]  i_Funct3,
    input         i_CSR_Imm,
    output [31:0] o_Result,
    output        o_Target_1,
    output        o_Branch_Taken,
    output [31:0] o_CSR_Wdata
);
    // RV_CODES BEGIN ASEL
    /* ALU input A */
    localparam [1:0] A_RS1  = 2'd0;
    localparam [1:0] A_PC   = 2'd1;
    localparam [1:0] A_ZERO = 2'd2;
    localparam [1:0] A_MDR  = 2'd3;   // loaded data, the AMO step
    // RV_CODES END

    /* ---------- ALU inputs ---------- */
    reg [31:0] t_A;
    always @(*) begin
        case (i_A_Sel)
            A_RS1:   t_A = i_Rs1_Data;
            A_PC:    t_A = i_PC;
            A_ZERO:  t_A = 32'b0;
            default: t_A = i_Load_Data;
        endcase
    end
    wire [31:0] w_B = i_B_Sel ? i_Immediate : i_Rs2_Data;

    RV_ALU u_alu (
        .i_A(t_A), .i_B(w_B), .i_ALU_Op(i_ALU_Op), .o_Result(o_Result)
    );

    wire [1:0] w_Low = t_A[1:0] + w_B[1:0];
    assign o_Target_1 = w_Low[1];

    /* ---------- branch compare, one bit wider for signed and unsigned ---------- */
    wire        w_Unsigned = i_Funct3[1];
    wire [32:0] w_Ca   = {~w_Unsigned & i_Rs1_Data[31], i_Rs1_Data};
    wire [32:0] w_Cb   = {~w_Unsigned & i_Rs2_Data[31], i_Rs2_Data};
    wire [32:0] w_Diff = w_Ca - w_Cb;
    wire        w_Equal = (i_Rs1_Data == i_Rs2_Data);
    wire        w_Base  = i_Funct3[2] ? w_Diff[32] : w_Equal;
    wire        w_Valid = i_Funct3[2] | ~i_Funct3[1];
    assign o_Branch_Taken = w_Valid & (w_Base ^ i_Funct3[0]);

    /* ---------- CSR write data ---------- */
    assign o_CSR_Wdata = i_CSR_Imm ? i_Zimm : i_Rs1_Data;
endmodule
