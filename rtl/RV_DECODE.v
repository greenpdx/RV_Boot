// RV_DECODE
// Instruction decode (was RV_DECODER, RV_IMM_GEN and the field part of
// RV_CSR_MUX). Combinational, from the instruction register.
//
// One table line per instruction gives a 26 bit control word
//   [25:22] unit  [21:19] sub op  [18:13] ALU op  [12:11] A  [10] B
//   [9:6] WB  [5:3] immediate format  [2:0] flags (illegal, CSR imm, rd)
// A word that matches no line is illegal. To add an instruction, add one
// line. The codes come from tools/rv_codes.py.
//
// Supported: RV32I, Zmmul, A (LR, SC, AMO), B (Zba, Zbb, Zbs), Zicsr,
// Zifencei (a NOP), MRET, WFI, FENCE, Xicrc. Illegal by design: DIV and
// REM, compressed words, SRET, reserved funct3 values, unary B ops with a
// wrong rs2 field, shift immediates with bit 25 set.
//
// Outputs
//   o_Rd o_Rs1 o_Rs2 o_Funct3   instruction fields. Funct3 is the branch
//                               condition, load and store size, MUL or CRC op
//   o_Unit o_Sub_Op             to RV_CONTROL_FSM
//   o_Reg_Write o_Illegal       to RV_CONTROL_FSM and RV_TRAP
//   o_ALU_Op o_ALU_A_Sel o_ALU_B_Sel   to RV_EXEC
//   o_WB_Sel                    to RV_REGFILE
//   o_Immediate                 sign extended immediate of the format the
//                               line names (I S B U J, or zero)
//   o_Zimm o_CSR_Imm            CSR immediate (the rs1 field) and its select
//   o_CSR_Addr o_CSR_Op         instruction bits 31:20 and 13:12
//   o_CSR_Src_Zero              the rs1 field is 0, CSRRS and CSRRC then
//                               do not write

module RV_DECODE (
    input  [31:0] i_Instruction,
    output [4:0]  o_Rd,
    output [4:0]  o_Rs1,
    output [4:0]  o_Rs2,
    output [2:0]  o_Funct3,
    output [3:0]  o_Unit,
    output [2:0]  o_Sub_Op,
    output        o_Reg_Write,
    output        o_Illegal,
    output [5:0]  o_ALU_Op,
    output [1:0]  o_ALU_A_Sel,
    output        o_ALU_B_Sel,
    output [3:0]  o_WB_Sel,
    output        o_CSR_Imm,
    output reg [31:0] o_Immediate,
    output [31:0] o_Zimm,
    output [11:0] o_CSR_Addr,
    output [1:0]  o_CSR_Op,
    output        o_CSR_Src_Zero
);
    // RV_CODES BEGIN UNIT SUB ALU ASEL BSEL WB IMM
    /* Unit, which block runs the instruction */
    localparam [3:0] U_ALU    = 4'd0;   // one ALU cycle, write rd
    localparam [3:0] U_LSU    = 4'd1;   // memory access, the sub op says which
    localparam [3:0] U_BRANCH = 4'd2;   // branch compare, target in the ALU (FSM core) or the PC adder (RVP_CORE)
    localparam [3:0] U_JUMP   = 4'd3;   // JAL and JALR
    localparam [3:0] U_MUL    = 4'd4;   // RV_IMUL, op is funct3
    localparam [3:0] U_CRC    = 4'd5;   // RV_XICRC, op is funct3
    localparam [3:0] U_CSR    = 4'd6;   // RV_CSR_FILE, op is funct3
    localparam [3:0] U_SYS    = 4'd7;   // ECALL EBREAK MRET WFI FENCE
    /* Sub op, which instruction inside the unit */
    localparam [2:0] S_NONE   = 3'd0;   // ALU, BRANCH, MUL, CRC, CSR use funct3
    localparam [2:0] S_LOAD   = 3'd0;   // LSU
    localparam [2:0] S_STORE  = 3'd1;   // LSU
    localparam [2:0] S_LR     = 3'd2;   // LSU, load and set the reservation
    localparam [2:0] S_SC     = 3'd3;   // LSU, store if reserved, rd = 0 or 1
    localparam [2:0] S_AMO    = 3'd4;   // LSU, load, ALU op, store
    localparam [2:0] S_JAL    = 3'd0;   // JUMP
    localparam [2:0] S_JALR   = 3'd1;   // JUMP, clear bit 0 of the target
    localparam [2:0] S_ECALL  = 3'd0;   // SYS
    localparam [2:0] S_EBREAK = 3'd1;   // SYS
    localparam [2:0] S_MRET   = 3'd2;   // SYS
    localparam [2:0] S_WFI    = 3'd3;   // SYS
    localparam [2:0] S_FENCE  = 3'd4;   // SYS, a NOP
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
    /* ALU input A */
    localparam [1:0] A_RS1  = 2'd0;
    localparam [1:0] A_PC   = 2'd1;
    localparam [1:0] A_ZERO = 2'd2;
    localparam [1:0] A_MDR  = 2'd3;   // loaded data, the AMO step
    /* ALU input B */
    localparam B_RS2 = 1'd0;
    localparam B_IMM = 1'd1;
    /* Value written to rd */
    localparam [3:0] WB_ALU  = 4'd0;
    localparam [3:0] WB_MEM  = 4'd1;   // load, LR, AMO old value
    localparam [3:0] WB_PC4  = 4'd2;   // JAL and JALR
    localparam [3:0] WB_CSR  = 4'd3;
    localparam [3:0] WB_MUL  = 4'd4;
    localparam [3:0] WB_CRC  = 4'd5;
    localparam [3:0] WB_ATOM = 4'd6;   // SC result, 0 stored, 1 failed
    /* Immediate format */
    localparam [2:0] IMM_I = 3'd0;
    localparam [2:0] IMM_S = 3'd1;
    localparam [2:0] IMM_B = 3'd2;
    localparam [2:0] IMM_U = 3'd3;
    localparam [2:0] IMM_J = 3'd4;
    localparam [2:0] IMM_Z = 3'd5;   // zero, LR SC AMO use rs1 alone
    // RV_CODES END
    localparam [5:0] ALU_X = ALU_ADD;   // ALU not used
    localparam [2:0] IMM_X = IMM_I;     // no immediate used
    /* Flags, OR them together */
    localparam [2:0] F_NONE    = 3'd0;
    localparam [2:0] F_RD      = 3'd1;  // writes rd
    localparam [2:0] F_CSR_IMM = 3'd2;  // CSR data from zimm
    localparam [2:0] F_ILLEGAL = 3'd4;

    localparam [25:0] C_ILLEGAL = {U_SYS, S_NONE, ALU_X, A_RS1, B_RS2, WB_ALU, IMM_X, F_ILLEGAL};
    reg [25:0] c;

    /* =================== Instruction table =================== */
    always @(*) begin
        casez (i_Instruction)
        //   funct7  rs2   rs1   f3  rd    opcode              unit      sub       alu       A       B      WB      imm    flags

        /* ---- RV32I upper immediate and jumps ---- */
        32'b???????_?????_?????_???_?????_0110111: c = {U_ALU,    S_NONE,   ALU_ADD,  A_ZERO, B_IMM, WB_ALU, IMM_U, F_RD};             // lui
        32'b???????_?????_?????_???_?????_0010111: c = {U_ALU,    S_NONE,   ALU_ADD,  A_PC,   B_IMM, WB_ALU, IMM_U, F_RD};             // auipc
        32'b???????_?????_?????_???_?????_1101111: c = {U_JUMP,   S_JAL,    ALU_ADD,  A_PC,   B_IMM, WB_PC4, IMM_J, F_RD};             // jal
        32'b???????_?????_?????_000_?????_1100111: c = {U_JUMP,   S_JALR,   ALU_ADD,  A_RS1,  B_IMM, WB_PC4, IMM_I, F_RD};             // jalr

        /* ---- RV32I branches, condition is funct3 ---- */
        32'b???????_?????_?????_000_?????_1100011: c = {U_BRANCH, S_NONE,   ALU_ADD,  A_PC,   B_IMM, WB_ALU, IMM_B, F_NONE};           // beq
        32'b???????_?????_?????_001_?????_1100011: c = {U_BRANCH, S_NONE,   ALU_ADD,  A_PC,   B_IMM, WB_ALU, IMM_B, F_NONE};           // bne
        32'b???????_?????_?????_100_?????_1100011: c = {U_BRANCH, S_NONE,   ALU_ADD,  A_PC,   B_IMM, WB_ALU, IMM_B, F_NONE};           // blt
        32'b???????_?????_?????_101_?????_1100011: c = {U_BRANCH, S_NONE,   ALU_ADD,  A_PC,   B_IMM, WB_ALU, IMM_B, F_NONE};           // bge
        32'b???????_?????_?????_110_?????_1100011: c = {U_BRANCH, S_NONE,   ALU_ADD,  A_PC,   B_IMM, WB_ALU, IMM_B, F_NONE};           // bltu
        32'b???????_?????_?????_111_?????_1100011: c = {U_BRANCH, S_NONE,   ALU_ADD,  A_PC,   B_IMM, WB_ALU, IMM_B, F_NONE};           // bgeu

        /* ---- RV32I loads and stores, size is funct3 ---- */
        32'b???????_?????_?????_000_?????_0000011: c = {U_LSU,    S_LOAD,   ALU_ADD,  A_RS1,  B_IMM, WB_MEM, IMM_I, F_RD};             // lb
        32'b???????_?????_?????_001_?????_0000011: c = {U_LSU,    S_LOAD,   ALU_ADD,  A_RS1,  B_IMM, WB_MEM, IMM_I, F_RD};             // lh
        32'b???????_?????_?????_010_?????_0000011: c = {U_LSU,    S_LOAD,   ALU_ADD,  A_RS1,  B_IMM, WB_MEM, IMM_I, F_RD};             // lw
        32'b???????_?????_?????_100_?????_0000011: c = {U_LSU,    S_LOAD,   ALU_ADD,  A_RS1,  B_IMM, WB_MEM, IMM_I, F_RD};             // lbu
        32'b???????_?????_?????_101_?????_0000011: c = {U_LSU,    S_LOAD,   ALU_ADD,  A_RS1,  B_IMM, WB_MEM, IMM_I, F_RD};             // lhu
        32'b???????_?????_?????_000_?????_0100011: c = {U_LSU,    S_STORE,  ALU_ADD,  A_RS1,  B_IMM, WB_ALU, IMM_S, F_NONE};           // sb
        32'b???????_?????_?????_001_?????_0100011: c = {U_LSU,    S_STORE,  ALU_ADD,  A_RS1,  B_IMM, WB_ALU, IMM_S, F_NONE};           // sh
        32'b???????_?????_?????_010_?????_0100011: c = {U_LSU,    S_STORE,  ALU_ADD,  A_RS1,  B_IMM, WB_ALU, IMM_S, F_NONE};           // sw

        /* ---- RV32I register-immediate ---- */
        32'b???????_?????_?????_000_?????_0010011: c = {U_ALU,    S_NONE,   ALU_ADD,  A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // addi
        32'b???????_?????_?????_010_?????_0010011: c = {U_ALU,    S_NONE,   ALU_SLT,  A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // slti
        32'b???????_?????_?????_011_?????_0010011: c = {U_ALU,    S_NONE,   ALU_SLTU, A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // sltiu
        32'b???????_?????_?????_100_?????_0010011: c = {U_ALU,    S_NONE,   ALU_XOR,  A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // xori
        32'b???????_?????_?????_110_?????_0010011: c = {U_ALU,    S_NONE,   ALU_OR,   A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // ori
        32'b???????_?????_?????_111_?????_0010011: c = {U_ALU,    S_NONE,   ALU_AND,  A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // andi
        32'b0000000_?????_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_SLL,  A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // slli
        32'b0000000_?????_?????_101_?????_0010011: c = {U_ALU,    S_NONE,   ALU_SRL,  A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // srli
        32'b0100000_?????_?????_101_?????_0010011: c = {U_ALU,    S_NONE,   ALU_SRA,  A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // srai

        /* ---- RV32I register-register ---- */
        32'b0000000_?????_?????_000_?????_0110011: c = {U_ALU,    S_NONE,   ALU_ADD,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // add
        32'b0100000_?????_?????_000_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SUB,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // sub
        32'b0000000_?????_?????_001_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SLL,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // sll
        32'b0000000_?????_?????_010_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SLT,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // slt
        32'b0000000_?????_?????_011_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SLTU, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // sltu
        32'b0000000_?????_?????_100_?????_0110011: c = {U_ALU,    S_NONE,   ALU_XOR,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // xor
        32'b0000000_?????_?????_101_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SRL,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // srl
        32'b0100000_?????_?????_101_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SRA,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // sra
        32'b0000000_?????_?????_110_?????_0110011: c = {U_ALU,    S_NONE,   ALU_OR,   A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // or
        32'b0000000_?????_?????_111_?????_0110011: c = {U_ALU,    S_NONE,   ALU_AND,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // and

        /* ---- Zmmul, op is funct3 ---- */
        32'b0000001_?????_?????_000_?????_0110011: c = {U_MUL,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_MUL, IMM_X, F_RD};             // mul
        32'b0000001_?????_?????_001_?????_0110011: c = {U_MUL,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_MUL, IMM_X, F_RD};             // mulh
        32'b0000001_?????_?????_010_?????_0110011: c = {U_MUL,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_MUL, IMM_X, F_RD};             // mulhsu
        32'b0000001_?????_?????_011_?????_0110011: c = {U_MUL,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_MUL, IMM_X, F_RD};             // mulhu

        /* ---- Xicrc, PLACEHOLDER encoding on custom-0, replace with the encoding from the RVBL-2 guide ---- */
        32'b0000000_?????_?????_000_?????_0001011: c = {U_CRC,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_CRC, IMM_X, F_RD};             // crc (placeholder)

        /* ---- Zicsr, op is funct3 ---- */
        32'b???????_?????_?????_001_?????_1110011: c = {U_CSR,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_CSR, IMM_X, F_RD};             // csrrw
        32'b???????_?????_?????_010_?????_1110011: c = {U_CSR,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_CSR, IMM_X, F_RD};             // csrrs
        32'b???????_?????_?????_011_?????_1110011: c = {U_CSR,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_CSR, IMM_X, F_RD};             // csrrc
        32'b???????_?????_?????_101_?????_1110011: c = {U_CSR,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_CSR, IMM_X, F_RD | F_CSR_IMM}; // csrrwi
        32'b???????_?????_?????_110_?????_1110011: c = {U_CSR,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_CSR, IMM_X, F_RD | F_CSR_IMM}; // csrrsi
        32'b???????_?????_?????_111_?????_1110011: c = {U_CSR,    S_NONE,   ALU_X,    A_RS1,  B_RS2, WB_CSR, IMM_X, F_RD | F_CSR_IMM}; // csrrci

        /* ---- System, exact encodings ---- */
        32'b0000000_00000_00000_000_00000_1110011: c = {U_SYS,    S_ECALL,  ALU_X,    A_RS1,  B_RS2, WB_ALU, IMM_X, F_NONE};           // ecall
        32'b0000000_00001_00000_000_00000_1110011: c = {U_SYS,    S_EBREAK, ALU_X,    A_RS1,  B_RS2, WB_ALU, IMM_X, F_NONE};           // ebreak
        32'b0011000_00010_00000_000_00000_1110011: c = {U_SYS,    S_MRET,   ALU_X,    A_RS1,  B_RS2, WB_ALU, IMM_X, F_NONE};           // mret
        32'b0001000_00101_00000_000_00000_1110011: c = {U_SYS,    S_WFI,    ALU_X,    A_RS1,  B_RS2, WB_ALU, IMM_X, F_NONE};           // wfi
        32'b???????_?????_?????_000_?????_0001111: c = {U_SYS,    S_FENCE,  ALU_X,    A_RS1,  B_RS2, WB_ALU, IMM_X, F_NONE};           // fence, fence.tso, pause
        32'b???????_?????_?????_001_?????_0001111: c = {U_SYS,    S_FENCE,  ALU_X,    A_RS1,  B_RS2, WB_ALU, IMM_X, F_NONE};           // fence.i (Zifencei), a NOP, see RV_CONTROL_FSM

        /* ---- A extension. The address is rs1 (IMM_Z gives rs1 + 0 for LR and SC,
                AMO uses the rs1 address select). aq and rl (bits 26:25) are do not
                care, a single in-order hart is already ordered. LR and AMO write the
                old value (WB_MEM), SC writes 0 or 1 from RV_MEM (WB_ATOM). The AMO
                op runs in RV_EXEC on the loaded word (A_MDR) and rs2. ---- */
        32'b00010??_00000_?????_010_?????_0101111: c = {U_LSU,    S_LR,     ALU_ADD,  A_RS1,  B_IMM, WB_MEM, IMM_Z, F_RD};             // lr.w
        32'b00011??_?????_?????_010_?????_0101111: c = {U_LSU,    S_SC,     ALU_ADD,  A_RS1,  B_IMM, WB_ATOM, IMM_Z, F_RD};            // sc.w
        32'b00001??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_PASS_B, A_MDR, B_RS2, WB_MEM, IMM_Z, F_RD};            // amoswap.w
        32'b00000??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_ADD,  A_MDR,  B_RS2, WB_MEM, IMM_Z, F_RD};             // amoadd.w
        32'b00100??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_XOR,  A_MDR,  B_RS2, WB_MEM, IMM_Z, F_RD};             // amoxor.w
        32'b01100??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_AND,  A_MDR,  B_RS2, WB_MEM, IMM_Z, F_RD};             // amoand.w
        32'b01000??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_OR,   A_MDR,  B_RS2, WB_MEM, IMM_Z, F_RD};             // amoor.w
        32'b10000??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_MIN,  A_MDR,  B_RS2, WB_MEM, IMM_Z, F_RD};             // amomin.w
        32'b10100??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_MAX,  A_MDR,  B_RS2, WB_MEM, IMM_Z, F_RD};             // amomax.w
        32'b11000??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_MINU, A_MDR,  B_RS2, WB_MEM, IMM_Z, F_RD};             // amominu.w
        32'b11100??_?????_?????_010_?????_0101111: c = {U_LSU,    S_AMO,    ALU_MAXU, A_MDR,  B_RS2, WB_MEM, IMM_Z, F_RD};             // amomaxu.w

        /* ---- Zba, address generation ---- */
        32'b0010000_?????_?????_010_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SH1A, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // sh1add
        32'b0010000_?????_?????_100_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SH2A, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // sh2add
        32'b0010000_?????_?????_110_?????_0110011: c = {U_ALU,    S_NONE,   ALU_SH3A, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // sh3add

        /* ---- Zbb, basic bit manipulation. Unary ops have a fixed rs2 field
                and only use rs1. rori and the immediate shift forms need bit 25
                clear on RV32. ---- */
        32'b0100000_?????_?????_111_?????_0110011: c = {U_ALU,    S_NONE,   ALU_ANDN, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // andn
        32'b0100000_?????_?????_110_?????_0110011: c = {U_ALU,    S_NONE,   ALU_ORN,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // orn
        32'b0100000_?????_?????_100_?????_0110011: c = {U_ALU,    S_NONE,   ALU_XNOR, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // xnor
        32'b0000101_?????_?????_100_?????_0110011: c = {U_ALU,    S_NONE,   ALU_MIN,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // min
        32'b0000101_?????_?????_110_?????_0110011: c = {U_ALU,    S_NONE,   ALU_MAX,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // max
        32'b0000101_?????_?????_101_?????_0110011: c = {U_ALU,    S_NONE,   ALU_MINU, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // minu
        32'b0000101_?????_?????_111_?????_0110011: c = {U_ALU,    S_NONE,   ALU_MAXU, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // maxu
        32'b0110000_?????_?????_001_?????_0110011: c = {U_ALU,    S_NONE,   ALU_ROL,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // rol
        32'b0110000_?????_?????_101_?????_0110011: c = {U_ALU,    S_NONE,   ALU_ROR,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // ror
        32'b0110000_?????_?????_101_?????_0010011: c = {U_ALU,    S_NONE,   ALU_ROR,  A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // rori
        32'b0110000_00000_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_CLZ,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // clz
        32'b0110000_00001_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_CTZ,  A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // ctz
        32'b0110000_00010_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_CPOP, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // cpop
        32'b0110000_00100_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_SEXTB, A_RS1, B_RS2, WB_ALU, IMM_X, F_RD};             // sext.b
        32'b0110000_00101_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_SEXTH, A_RS1, B_RS2, WB_ALU, IMM_X, F_RD};             // sext.h
        32'b0000100_00000_?????_100_?????_0110011: c = {U_ALU,    S_NONE,   ALU_ZEXTH, A_RS1, B_RS2, WB_ALU, IMM_X, F_RD};             // zext.h
        32'b0110100_11000_?????_101_?????_0010011: c = {U_ALU,    S_NONE,   ALU_REV8, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // rev8
        32'b0010100_00111_?????_101_?????_0010011: c = {U_ALU,    S_NONE,   ALU_ORCB, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // orc.b

        /* ---- Zbs, single bit, the bit number is rs2 or shamt ---- */
        32'b0010100_?????_?????_001_?????_0110011: c = {U_ALU,    S_NONE,   ALU_BSET, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // bset
        32'b0100100_?????_?????_001_?????_0110011: c = {U_ALU,    S_NONE,   ALU_BCLR, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // bclr
        32'b0110100_?????_?????_001_?????_0110011: c = {U_ALU,    S_NONE,   ALU_BINV, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // binv
        32'b0100100_?????_?????_101_?????_0110011: c = {U_ALU,    S_NONE,   ALU_BEXT, A_RS1,  B_RS2, WB_ALU, IMM_X, F_RD};             // bext
        32'b0010100_?????_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_BSET, A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // bseti
        32'b0100100_?????_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_BCLR, A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // bclri
        32'b0110100_?????_?????_001_?????_0010011: c = {U_ALU,    S_NONE,   ALU_BINV, A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // binvi
        32'b0100100_?????_?????_101_?????_0010011: c = {U_ALU,    S_NONE,   ALU_BEXT, A_RS1,  B_IMM, WB_ALU, IMM_I, F_RD};             // bexti

        default:                                   c = C_ILLEGAL;
        endcase
    end

    /* =================== Fields =================== */
    assign o_Rd        = i_Instruction[11:7];
    assign o_Rs1       = i_Instruction[19:15];
    assign o_Rs2       = i_Instruction[24:20];
    assign o_Funct3    = i_Instruction[14:12];
    assign o_Unit      = c[25:22];
    assign o_Sub_Op    = c[21:19];
    assign o_ALU_Op    = c[18:13];
    assign o_ALU_A_Sel = c[12:11];
    assign o_ALU_B_Sel = c[10];
    assign o_WB_Sel    = c[9:6];
    assign o_Reg_Write = c[0];
    assign o_CSR_Imm   = c[1];
    assign o_Illegal   = c[2];

    assign o_CSR_Addr     = i_Instruction[31:20];
    assign o_CSR_Op       = i_Instruction[13:12];
    assign o_CSR_Src_Zero = (i_Instruction[19:15] == 5'd0);
    assign o_Zimm         = {27'b0, i_Instruction[19:15]};

    /* =================== Immediate =================== */
    wire        w_Sign  = i_Instruction[31];
    wire [31:0] w_I_Imm = {{20{w_Sign}}, i_Instruction[31:20]};
    wire [31:0] w_S_Imm = {{20{w_Sign}}, i_Instruction[31:25], i_Instruction[11:7]};
    wire [31:0] w_B_Imm = {{19{w_Sign}}, i_Instruction[31], i_Instruction[7],
                           i_Instruction[30:25], i_Instruction[11:8], 1'b0};
    wire [31:0] w_U_Imm = {i_Instruction[31:12], 12'b0};
    wire [31:0] w_J_Imm = {{11{w_Sign}}, i_Instruction[31], i_Instruction[19:12],
                           i_Instruction[20], i_Instruction[30:21], 1'b0};
    always @(*) begin
        case (c[5:3])
            IMM_S:   o_Immediate = w_S_Imm;
            IMM_B:   o_Immediate = w_B_Imm;
            IMM_U:   o_Immediate = w_U_Imm;
            IMM_J:   o_Immediate = w_J_Imm;
            IMM_Z:   o_Immediate = 32'b0;
            default: o_Immediate = w_I_Imm;
        endcase
    end
endmodule
