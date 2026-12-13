// REF_RV_ALU, the block as it was before the December 2026 refactor.
// Kept only as the golden model for the equivalence tests in tb/. Not part of the chip.
// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_ALU
// RV32I integer ALU plus the A extension AMO ops and the B extension
// (Zba, Zbb, Zbs), purely combinational.
// Op codes must match RV_DECODER.

// i_ALU_Op is 6 bits, 64 codes. Built
//   0 to 9   RV32I  add sub and or xor sll srl sra slt sltu
//   12       pass B, AMOSWAP (the new value is rs2)
//   13 to 15 Zbb    andn orn xnor
//   16 to 19 Zbb    min max minu maxu, also AMOMIN AMOMAX AMOMINU AMOMAXU
//   20 to 26 Zbb    rol ror sext.b sext.h zext.h rev8 orc.b
//   27 to 29 Zba    sh1add sh2add sh3add
//   30 to 33 Zbs    bset bclr binv bext (also the immediate forms)
//   34 to 36 Zbb    clz ctz cpop
// Unary ops (sext zext rev8 orc clz ctz cpop) use only A.
// Other codes return 0. Planned, Zicond 10 czero.eqz, 11 czero.nez
module REF_RV_ALU (
    input  [31:0] i_A,
    input  [31:0] i_B,
    input  [5:0]  i_ALU_Op,
    output reg [31:0] o_Result
);
    /* ALU Operations */
    localparam c_ALU_OP_ADD = 6'd0;
    localparam c_ALU_OP_SUB = 6'd1;
    localparam c_ALU_OP_AND = 6'd2;
    localparam c_ALU_OP_OR = 6'd3;
    localparam c_ALU_OP_XOR = 6'd4;
    localparam c_ALU_OP_SLL = 6'd5;
    localparam c_ALU_OP_SRL = 6'd6;
    localparam c_ALU_OP_SRA = 6'd7;
    localparam c_ALU_OP_SLT = 6'd8;
    localparam c_ALU_OP_SLTU = 6'd9;
    localparam c_ALU_OP_PASS_B = 6'd12;
    localparam c_ALU_OP_MIN  = 6'd16;
    localparam c_ALU_OP_MAX  = 6'd17;
    localparam c_ALU_OP_MINU = 6'd18;
    localparam c_ALU_OP_MAXU = 6'd19;
    localparam c_ALU_OP_ANDN   = 6'd13;
    localparam c_ALU_OP_ORN    = 6'd14;
    localparam c_ALU_OP_XNOR   = 6'd15;
    localparam c_ALU_OP_ROL    = 6'd20;
    localparam c_ALU_OP_ROR    = 6'd21;
    localparam c_ALU_OP_SEXT_B = 6'd22;
    localparam c_ALU_OP_SEXT_H = 6'd23;
    localparam c_ALU_OP_ZEXT_H = 6'd24;
    localparam c_ALU_OP_REV8   = 6'd25;
    localparam c_ALU_OP_ORC_B  = 6'd26;
    localparam c_ALU_OP_SH1ADD = 6'd27;
    localparam c_ALU_OP_SH2ADD = 6'd28;
    localparam c_ALU_OP_SH3ADD = 6'd29;
    localparam c_ALU_OP_BSET   = 6'd30;
    localparam c_ALU_OP_BCLR   = 6'd31;
    localparam c_ALU_OP_BINV   = 6'd32;
    localparam c_ALU_OP_BEXT   = 6'd33;
    localparam c_ALU_OP_CLZ    = 6'd34;
    localparam c_ALU_OP_CTZ    = 6'd35;
    localparam c_ALU_OP_CPOP   = 6'd36;

    /* Only the low 5 bits shift, as RV32I requires (also for SLLI, SRLI, SRAI) */
    wire [4:0] w_Shamt = i_B[4:0];
    wire       w_Lt_S  = $signed(i_A) < $signed(i_B);
    wire       w_Lt_U  = i_A < i_B;

    /* Zbb rotates, a shift by 32 gives 0 so a rotate by 0 is just i_A */
    wire [5:0]  w_Shamt_Inv = 6'd32 - {1'b0, w_Shamt};
    wire [31:0] w_Rol = (i_A << w_Shamt) | (i_A >> w_Shamt_Inv);
    wire [31:0] w_Ror = (i_A >> w_Shamt) | (i_A << w_Shamt_Inv);

    /* Zbs single bit mask */
    wire [31:0] w_Bit = 32'b1 << w_Shamt;

    /* clz and ctz share one leading zero counter, ctz counts on A with
       its bits reversed. Five halving steps, then 32 when A is zero. */
    wire [31:0] w_Rev  = {i_A[0],i_A[1],i_A[2],i_A[3],i_A[4],i_A[5],i_A[6],i_A[7],i_A[8],i_A[9],i_A[10],i_A[11],i_A[12],i_A[13],i_A[14],i_A[15],i_A[16],i_A[17],i_A[18],i_A[19],i_A[20],i_A[21],i_A[22],i_A[23],i_A[24],i_A[25],i_A[26],i_A[27],i_A[28],i_A[29],i_A[30],i_A[31]};
    wire [31:0] w_Z0   = (i_ALU_Op == c_ALU_OP_CTZ) ? w_Rev : i_A;
    wire        w_Z16  = ~|w_Z0[31:16];
    wire [31:0] w_Z1   = w_Z16 ? {w_Z0[15:0], 16'b0} : w_Z0;
    wire        w_Z8   = ~|w_Z1[31:24];
    wire [31:0] w_Z2   = w_Z8 ? {w_Z1[23:0], 8'b0} : w_Z1;
    wire        w_Z4   = ~|w_Z2[31:28];
    wire [31:0] w_Z3   = w_Z4 ? {w_Z2[27:0], 4'b0} : w_Z2;
    wire        w_Z2b  = ~|w_Z3[31:30];
    wire [31:0] w_Z4v  = w_Z2b ? {w_Z3[29:0], 2'b0} : w_Z3;
    wire        w_Z1b  = ~w_Z4v[31];
    wire [5:0]  w_Lead = (i_A == 32'b0) ? 6'd32 : {1'b0, w_Z16, w_Z8, w_Z4, w_Z2b, w_Z1b};

    /* cpop, an adder tree */
    wire [5:0]  w_Pop = {5'b0, i_A[0]} + {5'b0, i_A[1]} + {5'b0, i_A[2]} + {5'b0, i_A[3]} + {5'b0, i_A[4]} + {5'b0, i_A[5]} + {5'b0, i_A[6]} + {5'b0, i_A[7]}
                        + {5'b0, i_A[8]} + {5'b0, i_A[9]} + {5'b0, i_A[10]} + {5'b0, i_A[11]} + {5'b0, i_A[12]} + {5'b0, i_A[13]} + {5'b0, i_A[14]} + {5'b0, i_A[15]}
                        + {5'b0, i_A[16]} + {5'b0, i_A[17]} + {5'b0, i_A[18]} + {5'b0, i_A[19]} + {5'b0, i_A[20]} + {5'b0, i_A[21]} + {5'b0, i_A[22]} + {5'b0, i_A[23]}
                        + {5'b0, i_A[24]} + {5'b0, i_A[25]} + {5'b0, i_A[26]} + {5'b0, i_A[27]} + {5'b0, i_A[28]} + {5'b0, i_A[29]} + {5'b0, i_A[30]} + {5'b0, i_A[31]};

    always @(*) begin
        case (i_ALU_Op)
            c_ALU_OP_ADD:  o_Result = i_A + i_B;
            c_ALU_OP_SUB:  o_Result = i_A - i_B;
            c_ALU_OP_AND:  o_Result = i_A & i_B;
            c_ALU_OP_OR:   o_Result = i_A | i_B;
            c_ALU_OP_XOR:  o_Result = i_A ^ i_B;
            c_ALU_OP_SLL:  o_Result = i_A << w_Shamt;
            c_ALU_OP_SRL:  o_Result = i_A >> w_Shamt;
            c_ALU_OP_SRA:  o_Result = $signed(i_A) >>> w_Shamt;
            c_ALU_OP_SLT:  o_Result = {31'b0, w_Lt_S};
            c_ALU_OP_SLTU: o_Result = {31'b0, w_Lt_U};
            c_ALU_OP_PASS_B: o_Result = i_B;
            c_ALU_OP_MIN:  o_Result = w_Lt_S ? i_A : i_B;
            c_ALU_OP_MAX:  o_Result = w_Lt_S ? i_B : i_A;
            c_ALU_OP_MINU: o_Result = w_Lt_U ? i_A : i_B;
            c_ALU_OP_MAXU: o_Result = w_Lt_U ? i_B : i_A;
            c_ALU_OP_ANDN:   o_Result = i_A & ~i_B;
            c_ALU_OP_ORN:    o_Result = i_A | ~i_B;
            c_ALU_OP_XNOR:   o_Result = ~(i_A ^ i_B);
            c_ALU_OP_ROL:    o_Result = w_Rol;
            c_ALU_OP_ROR:    o_Result = w_Ror;
            c_ALU_OP_SEXT_B: o_Result = {{24{i_A[7]}}, i_A[7:0]};
            c_ALU_OP_SEXT_H: o_Result = {{16{i_A[15]}}, i_A[15:0]};
            c_ALU_OP_ZEXT_H: o_Result = {16'b0, i_A[15:0]};
            c_ALU_OP_REV8:   o_Result = {i_A[7:0], i_A[15:8], i_A[23:16], i_A[31:24]};
            c_ALU_OP_ORC_B:  o_Result = {{8{|i_A[31:24]}}, {8{|i_A[23:16]}}, {8{|i_A[15:8]}}, {8{|i_A[7:0]}}};
            c_ALU_OP_SH1ADD: o_Result = {i_A[30:0], 1'b0} + i_B;
            c_ALU_OP_SH2ADD: o_Result = {i_A[29:0], 2'b0} + i_B;
            c_ALU_OP_SH3ADD: o_Result = {i_A[28:0], 3'b0} + i_B;
            c_ALU_OP_BSET:   o_Result = i_A | w_Bit;
            c_ALU_OP_BCLR:   o_Result = i_A & ~w_Bit;
            c_ALU_OP_BINV:   o_Result = i_A ^ w_Bit;
            c_ALU_OP_BEXT:   o_Result = {31'b0, |(i_A & w_Bit)};
            c_ALU_OP_CLZ:    o_Result = {26'b0, w_Lead};
            c_ALU_OP_CTZ:    o_Result = {26'b0, w_Lead};
            c_ALU_OP_CPOP:   o_Result = {26'b0, w_Pop};
            default:       o_Result = 32'b0;
        endcase
    end

endmodule
