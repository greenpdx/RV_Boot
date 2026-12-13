// RV_ALU
// Integer ALU for RV32I, the A extension AMO ops and the B extension
// (Zba, Zbb, Zbs). Combinational, used inside RV_EXEC.
//
// Built around three shared parts, so each new op costs a mux leg and
// not a new adder or shifter.
//   Adder    one 33 bit add of X + Y + carry in.
//            X is A, or A shifted left 1, 2 or 3 (sh1add sh2add sh3add).
//            Y is B, or NOT B with carry in 1 for sub and every compare.
//            Less than (signed and unsigned) comes from the same
//            subtract, and feeds slt sltu min max minu maxu.
//   Shifter  one 32 bit rotate right, five mux levels. A left shift or
//            rotate turns A around before and the result around after.
//            A mask of the low bits makes a rotate into a logical shift,
//            and the sign fills the rest for sra. bext is bit 0 of it.
//   NOT B    the same inverted B serves andn, orn and xnor.
// Small side functions (bset bclr binv, sext zext rev8 orc.b, clz ctz
// cpop) stand alone. clz and ctz share one counter, ctz counts on A
// turned around.
//
// i_ALU_Op is 6 bits, codes from tools/rv_codes.py. Unary ops use only
// A. Shifts and bit numbers use B[4:0]. Codes that are not listed give 0
// (10 and 11 are kept for Zicond).

module RV_ALU (
    input  [31:0] i_A,
    input  [31:0] i_B,
    input  [5:0]  i_ALU_Op,
    output reg [31:0] o_Result
);
    // RV_CODES BEGIN ALU
    /* ALU operations */
    localparam [5:0] ALU_ADD    = 6'd0;
    localparam [5:0] ALU_SUB    = 6'd1;
    localparam [5:0] ALU_AND    = 6'd2;
    localparam [5:0] ALU_OR     = 6'd3;
    localparam [5:0] ALU_XOR    = 6'd4;
    localparam [5:0] ALU_SLL    = 6'd5;
    localparam [5:0] ALU_SRL    = 6'd6;
    localparam [5:0] ALU_SRA    = 6'd7;
    localparam [5:0] ALU_SLT    = 6'd8;
    localparam [5:0] ALU_SLTU   = 6'd9;
    localparam [5:0] ALU_PASS_B = 6'd12;   // AMOSWAP
    localparam [5:0] ALU_ANDN   = 6'd13;   // Zbb
    localparam [5:0] ALU_ORN    = 6'd14;   // Zbb
    localparam [5:0] ALU_XNOR   = 6'd15;   // Zbb
    localparam [5:0] ALU_MIN    = 6'd16;   // Zbb and AMOMIN
    localparam [5:0] ALU_MAX    = 6'd17;   // Zbb and AMOMAX
    localparam [5:0] ALU_MINU   = 6'd18;   // Zbb and AMOMINU
    localparam [5:0] ALU_MAXU   = 6'd19;   // Zbb and AMOMAXU
    localparam [5:0] ALU_ROL    = 6'd20;   // Zbb
    localparam [5:0] ALU_ROR    = 6'd21;   // Zbb, also rori
    localparam [5:0] ALU_SEXTB  = 6'd22;   // Zbb
    localparam [5:0] ALU_SEXTH  = 6'd23;   // Zbb
    localparam [5:0] ALU_ZEXTH  = 6'd24;   // Zbb
    localparam [5:0] ALU_REV8   = 6'd25;   // Zbb
    localparam [5:0] ALU_ORCB   = 6'd26;   // Zbb
    localparam [5:0] ALU_SH1A   = 6'd27;   // Zba
    localparam [5:0] ALU_SH2A   = 6'd28;   // Zba
    localparam [5:0] ALU_SH3A   = 6'd29;   // Zba
    localparam [5:0] ALU_BSET   = 6'd30;   // Zbs
    localparam [5:0] ALU_BCLR   = 6'd31;   // Zbs
    localparam [5:0] ALU_BINV   = 6'd32;   // Zbs
    localparam [5:0] ALU_BEXT   = 6'd33;   // Zbs
    localparam [5:0] ALU_CLZ    = 6'd34;   // Zbb
    localparam [5:0] ALU_CTZ    = 6'd35;   // Zbb
    localparam [5:0] ALU_CPOP   = 6'd36;   // Zbb
    // RV_CODES END

    wire [4:0] w_Shamt = i_B[4:0];

    /* ---------- adder ---------- */
    wire w_Cmp = (i_ALU_Op == ALU_SLT) | (i_ALU_Op == ALU_SLTU) | (i_ALU_Op == ALU_MIN) |
                 (i_ALU_Op == ALU_MAX) | (i_ALU_Op == ALU_MINU) | (i_ALU_Op == ALU_MAXU);
    wire w_Sub = (i_ALU_Op == ALU_SUB) | w_Cmp;
    wire w_Inv = w_Sub | (i_ALU_Op == ALU_ANDN) | (i_ALU_Op == ALU_ORN) | (i_ALU_Op == ALU_XNOR);
    wire [31:0] w_Y = w_Inv ? ~i_B : i_B;
    wire [31:0] w_X = (i_ALU_Op == ALU_SH1A) ? {i_A[30:0], 1'b0} :
                      (i_ALU_Op == ALU_SH2A) ? {i_A[29:0], 2'b0} :
                      (i_ALU_Op == ALU_SH3A) ? {i_A[28:0], 3'b0} : i_A;
    wire [32:0] w_Sum  = {1'b0, w_X} + {1'b0, w_Y} + {32'b0, w_Sub};
    wire        w_Lt_U = ~w_Sum[32];
    wire        w_Lt_S = (i_A[31] ^ i_B[31]) ? i_A[31] : w_Sum[31];

    /* ---------- shifter, a rotate right ---------- */
    wire        w_Left = (i_ALU_Op == ALU_SLL) | (i_ALU_Op == ALU_ROL);
    wire [31:0] w_Rev  = {i_A[0],i_A[1],i_A[2],i_A[3],i_A[4],i_A[5],i_A[6],i_A[7],i_A[8],i_A[9],i_A[10],i_A[11],i_A[12],i_A[13],i_A[14],i_A[15],i_A[16],i_A[17],i_A[18],i_A[19],i_A[20],i_A[21],i_A[22],i_A[23],i_A[24],i_A[25],i_A[26],i_A[27],i_A[28],i_A[29],i_A[30],i_A[31]};
    wire [31:0] w_R0   = w_Left ? w_Rev : i_A;
    wire [31:0] w_R1   = w_Shamt[0] ? {w_R0[0],    w_R0[31:1]}  : w_R0;
    wire [31:0] w_R2   = w_Shamt[1] ? {w_R1[1:0],  w_R1[31:2]}  : w_R1;
    wire [31:0] w_R3   = w_Shamt[2] ? {w_R2[3:0],  w_R2[31:4]}  : w_R2;
    wire [31:0] w_R4   = w_Shamt[3] ? {w_R3[7:0],  w_R3[31:8]}  : w_R3;
    wire [31:0] w_Rot  = w_Shamt[4] ? {w_R4[15:0], w_R4[31:16]} : w_R4;
    wire [31:0] w_Keep = 32'hFFFF_FFFF >> w_Shamt;
    wire        w_Fill = (i_ALU_Op == ALU_SRA) & i_A[31];
    wire        w_Rotate = (i_ALU_Op == ALU_ROL) | (i_ALU_Op == ALU_ROR);
    wire [31:0] w_Sh   = w_Rotate ? w_Rot : ((w_Rot & w_Keep) | (~w_Keep & {32{w_Fill}}));
    wire [31:0] w_Sh_L = {w_Sh[0],w_Sh[1],w_Sh[2],w_Sh[3],w_Sh[4],w_Sh[5],w_Sh[6],w_Sh[7],w_Sh[8],w_Sh[9],w_Sh[10],w_Sh[11],w_Sh[12],w_Sh[13],w_Sh[14],w_Sh[15],w_Sh[16],w_Sh[17],w_Sh[18],w_Sh[19],w_Sh[20],w_Sh[21],w_Sh[22],w_Sh[23],w_Sh[24],w_Sh[25],w_Sh[26],w_Sh[27],w_Sh[28],w_Sh[29],w_Sh[30],w_Sh[31]};

    /* ---------- single bit ---------- */
    wire [31:0] w_Bit = 32'b1 << w_Shamt;

    /* ---------- clz and ctz, five halving steps, 32 when A is zero ---------- */
    wire [31:0] w_Z0   = (i_ALU_Op == ALU_CTZ) ? w_Rev : i_A;
    wire        w_Z16  = ~|w_Z0[31:16];
    wire [31:0] w_Z1   = w_Z16 ? {w_Z0[15:0], 16'b0} : w_Z0;
    wire        w_Z8   = ~|w_Z1[31:24];
    wire [31:0] w_Z2   = w_Z8 ? {w_Z1[23:0], 8'b0} : w_Z1;
    wire        w_Z4   = ~|w_Z2[31:28];
    wire [31:0] w_Z3   = w_Z4 ? {w_Z2[27:0], 4'b0} : w_Z2;
    wire        w_Z2b  = ~|w_Z3[31:30];
    wire        w_Z1b  = w_Z2b ? ~w_Z3[29] : ~w_Z3[31];
    wire [5:0]  w_Lead = (i_A == 32'b0) ? 6'd32 : {1'b0, w_Z16, w_Z8, w_Z4, w_Z2b, w_Z1b};

    /* ---------- cpop, an adder tree ---------- */
    wire [5:0]  w_Pop = {5'b0, i_A[0]} + {5'b0, i_A[1]} + {5'b0, i_A[2]} + {5'b0, i_A[3]} + {5'b0, i_A[4]} + {5'b0, i_A[5]} + {5'b0, i_A[6]} + {5'b0, i_A[7]}
                        + {5'b0, i_A[8]} + {5'b0, i_A[9]} + {5'b0, i_A[10]} + {5'b0, i_A[11]} + {5'b0, i_A[12]} + {5'b0, i_A[13]} + {5'b0, i_A[14]} + {5'b0, i_A[15]}
                        + {5'b0, i_A[16]} + {5'b0, i_A[17]} + {5'b0, i_A[18]} + {5'b0, i_A[19]} + {5'b0, i_A[20]} + {5'b0, i_A[21]} + {5'b0, i_A[22]} + {5'b0, i_A[23]}
                        + {5'b0, i_A[24]} + {5'b0, i_A[25]} + {5'b0, i_A[26]} + {5'b0, i_A[27]} + {5'b0, i_A[28]} + {5'b0, i_A[29]} + {5'b0, i_A[30]} + {5'b0, i_A[31]};

    always @(*) begin
        case (i_ALU_Op)
            ALU_ADD, ALU_SUB, ALU_SH1A, ALU_SH2A, ALU_SH3A:
                        o_Result = w_Sum[31:0];
            ALU_SLT:    o_Result = {31'b0, w_Lt_S};
            ALU_SLTU:   o_Result = {31'b0, w_Lt_U};
            ALU_MIN:    o_Result = w_Lt_S ? i_A : i_B;
            ALU_MAX:    o_Result = w_Lt_S ? i_B : i_A;
            ALU_MINU:   o_Result = w_Lt_U ? i_A : i_B;
            ALU_MAXU:   o_Result = w_Lt_U ? i_B : i_A;
            ALU_AND, ALU_ANDN: o_Result = i_A & w_Y;
            ALU_OR, ALU_ORN:   o_Result = i_A | w_Y;
            ALU_XOR, ALU_XNOR: o_Result = i_A ^ w_Y;
            ALU_SRL, ALU_SRA, ALU_ROR: o_Result = w_Sh;
            ALU_SLL, ALU_ROL:  o_Result = w_Sh_L;
            ALU_PASS_B: o_Result = i_B;
            ALU_SEXTB:  o_Result = {{24{i_A[7]}}, i_A[7:0]};
            ALU_SEXTH:  o_Result = {{16{i_A[15]}}, i_A[15:0]};
            ALU_ZEXTH:  o_Result = {16'b0, i_A[15:0]};
            ALU_REV8:   o_Result = {i_A[7:0], i_A[15:8], i_A[23:16], i_A[31:24]};
            ALU_ORCB:   o_Result = {{8{|i_A[31:24]}}, {8{|i_A[23:16]}}, {8{|i_A[15:8]}}, {8{|i_A[7:0]}}};
            ALU_BSET:   o_Result = i_A | w_Bit;
            ALU_BCLR:   o_Result = i_A & ~w_Bit;
            ALU_BINV:   o_Result = i_A ^ w_Bit;
            ALU_BEXT:   o_Result = {31'b0, w_Rot[0]};
            ALU_CLZ, ALU_CTZ: o_Result = {26'b0, w_Lead};
            ALU_CPOP:   o_Result = {26'b0, w_Pop};
            default:    o_Result = 32'b0;
        endcase
    end
endmodule
