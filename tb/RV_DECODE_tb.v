// RV_DECODE testbench, self-checking
// Part 1, vectors. Expected values come from a separate Python
// description of each instruction, written from the RISC-V spec.
// Every supported instruction 12 times with random register and
// immediate fields, plus 27 kinds of illegal encodings. Then the B
// extension (Zba, Zbb, Zbs) 12 times each plus B illegal encodings,
// from tools/gen_decoder_b_vectors.py.
// Also checks rd, rs1, rs2, funct3, the CSR fields and zimm on every
// instruction, and the immediate against the old RV_IMM_GEN
// (tb/ref/REF_RV_IMM_GEN.v) with the format the vector names.
// Part 2, 200000 random words, half of them steered to real opcodes,
// against the old RV_DECODER, RV_IMM_GEN and RV_CSR_MUX kept in tb/ref.
// Sub-op: LSU 0 load 1 store 2 lr 3 sc 4 amo, JUMP 0 jal 1 jalr, SYS 0 ecall 1 ebreak 2 mret 3 wfi 4 fence.

module testbench();

reg  [31:0] i_Instruction = 32'h0000000F;
wire [4:0]  o_Rd, o_Rs1, o_Rs2;
wire [2:0]  o_Funct3;
wire [3:0]  o_Unit;
wire [5:0]  o_ALU_Op;
wire [2:0]  o_Sub_Op;
wire [1:0]  o_ALU_A_Sel;
wire        o_ALU_B_Sel;
wire [3:0]  o_WB_Sel;
wire [31:0] o_Immediate, o_Zimm, r_Imm_V, r_Imm_E;
wire [11:0] o_CSR_Addr;
wire [1:0]  o_CSR_Op;
wire        o_CSR_Src_Zero;
reg  [2:0]  e_Imm = 3'd0;
wire        o_Reg_Write, o_CSR_Imm, o_Illegal;

integer errors = 0;
integer total  = 0;

RV_DECODE dut (
    .i_Instruction(i_Instruction),
    .o_Rd(o_Rd), .o_Rs1(o_Rs1), .o_Rs2(o_Rs2), .o_Funct3(o_Funct3),
    .o_Unit(o_Unit), .o_Sub_Op(o_Sub_Op), .o_Reg_Write(o_Reg_Write), .o_Illegal(o_Illegal),
    .o_ALU_Op(o_ALU_Op), .o_ALU_A_Sel(o_ALU_A_Sel), .o_ALU_B_Sel(o_ALU_B_Sel),
    .o_WB_Sel(o_WB_Sel), .o_CSR_Imm(o_CSR_Imm), .o_Immediate(o_Immediate), .o_Zimm(o_Zimm),
    .o_CSR_Addr(o_CSR_Addr), .o_CSR_Op(o_CSR_Op), .o_CSR_Src_Zero(o_CSR_Src_Zero)
);
/* the old blocks, the reference */
wire [4:0]  q_Rd, q_Rs1, q_Rs2;
wire [2:0]  q_Funct3, q_Sub_Op, q_Imm_Sel;
wire [3:0]  q_Unit, q_WB_Sel;
wire [5:0]  q_ALU_Op;
wire [1:0]  q_A_Sel, q_CSR_Op;
wire        q_B_Sel, q_Reg_Write, q_CSR_Imm, q_Illegal, q_Src_Zero;
wire [31:0] q_Zimm, q_Wdata;
wire [11:0] q_CSR_Addr;
REF_RV_DECODER ref_dec (
    .i_Instruction(i_Instruction),
    .o_Rd(q_Rd), .o_Rs1(q_Rs1), .o_Rs2(q_Rs2), .o_Funct3(q_Funct3),
    .o_Unit(q_Unit), .o_Sub_Op(q_Sub_Op), .o_Reg_Write(q_Reg_Write), .o_Illegal(q_Illegal),
    .o_ALU_Op(q_ALU_Op), .o_ALU_A_Sel(q_A_Sel), .o_ALU_B_Sel(q_B_Sel),
    .o_WB_Sel(q_WB_Sel), .o_Imm_Sel(q_Imm_Sel), .o_CSR_Imm(q_CSR_Imm)
);
REF_RV_IMM_GEN ref_imm_v (.i_Instruction(i_Instruction), .i_Imm_Sel(e_Imm), .o_Immediate(r_Imm_V), .o_Zimm());
REF_RV_IMM_GEN ref_imm_e (.i_Instruction(i_Instruction), .i_Imm_Sel(q_Imm_Sel), .o_Immediate(r_Imm_E), .o_Zimm(q_Zimm));
REF_RV_CSR_MUX ref_csr (
    .i_Instruction(i_Instruction), .i_Rs1_Data(32'h0), .i_Zimm(32'h0), .i_CSR_Imm(1'b0),
    .o_CSR_Addr(q_CSR_Addr), .o_CSR_Op(q_CSR_Op), .o_CSR_Src_Zero(q_Src_Zero), .o_CSR_Wdata(q_Wdata)
);

/* Flags in the order {Illegal, CSR_Imm, Reg_Write} */
wire [2:0] w_Flags = {o_Illegal, o_CSR_Imm, o_Reg_Write};

/* Expected value e is packed {unit 4, sub 3, alu 6, A 2, B 1, WB 4, imm 3, flags 3},
   flags are {Illegal, CSR_Imm, Reg_Write}. Values come from the Python model. */
task c(input [31:0] ins, input [25:0] e);
    reg bad;
    begin
        i_Instruction = ins; e_Imm = e[5:3];
        #1;
        total = total + 1;
        bad = (w_Flags !== e[2:0]) || (o_Unit !== e[25:22]) ||
              (o_Rd !== ins[11:7]) || (o_Rs1 !== ins[19:15]) ||
              (o_Rs2 !== ins[24:20]) || (o_Funct3 !== ins[14:12]) ||
              (o_CSR_Addr !== ins[31:20]) || (o_CSR_Op !== ins[13:12]) ||
              (o_CSR_Src_Zero !== (ins[19:15] == 5'd0)) || (o_Zimm !== {27'b0, ins[19:15]});
        if (!e[2])
            bad = bad || (o_Sub_Op !== e[21:19]) || (o_ALU_Op !== e[18:13]) ||
                         (o_ALU_A_Sel !== e[12:11]) || (o_ALU_B_Sel !== e[10]) ||
                         (o_WB_Sel !== e[9:6]) || (o_Immediate !== r_Imm_V);
        if (bad) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("FAIL ins=%h got unit %0d sub %0d alu %0d A %0d B %0d WB %0d imm %h flags %b, expected %h",
                         ins, o_Unit, o_Sub_Op, o_ALU_Op, o_ALU_A_Sel, o_ALU_B_Sel,
                         o_WB_Sel, o_Immediate, w_Flags, e);
        end
    end
endtask
/* part 2, one random word against the old blocks */
integer n;
reg [31:0] w;
reg [6:0]  opc;
task eq(input [31:0] ins);
    reg bad;
    begin
        i_Instruction = ins;
        #1;
        total = total + 1;
        bad = ({o_Rd, o_Rs1, o_Rs2, o_Funct3} !== {q_Rd, q_Rs1, q_Rs2, q_Funct3}) ||
              ({o_Unit, o_Sub_Op, o_ALU_Op, o_ALU_A_Sel, o_ALU_B_Sel, o_WB_Sel} !==
               {q_Unit, q_Sub_Op, q_ALU_Op, q_A_Sel, q_B_Sel, q_WB_Sel}) ||
              ({o_Illegal, o_CSR_Imm, o_Reg_Write} !== {q_Illegal, q_CSR_Imm, q_Reg_Write}) ||
              (o_Immediate !== r_Imm_E) || (o_Zimm !== q_Zimm) ||
              (o_CSR_Addr !== q_CSR_Addr) || (o_CSR_Op !== q_CSR_Op) || (o_CSR_Src_Zero !== q_Src_Zero);
        if (bad) begin
            errors = errors + 1;
            if (errors <= 20) $display("FAIL ins=%h differs from the old decoder", ins);
        end
    end
endtask

initial begin
c(32'h00108073,26'h1c00004);//illegal_ebreak_with_rs1
c(32'h71ec4f83,26'h0400441);//lbu
c(32'h87a08f8f,26'h1e00000);//fence
c(32'h01e1a373,26'h18000c1);//csrrs
c(32'h01f40a0b,26'h1400141);//crc
c(32'h00888b0b,26'h1400141);//crc
c(32'h03729633,26'h1000101);//mulh
c(32'h7731c173,26'h1c00004);//illegal_csr_f3_100
c(32'h00831a13,26'h000a401);//slli
c(32'h10200073,26'h1c00004);//illegal_sret
c(32'h01aeaeaf,26'h0601869);//amoadd.w
c(32'h10200073,26'h1c00004);//illegal_sret
c(32'he3f21aa3,26'h0480408);//sh
c(32'hc04e07e7,26'h0c80481);//jalr
c(32'h012ed5b3,26'h000c001);//srl
c(32'hbb049a6f,26'h0c00ca1);//jal
c(32'h30200073,26'h1d00000);//mret
c(32'ha2e0cdf3,26'h1c00004);//illegal_csr_f3_100
c(32'h5c3d7e83,26'h1c00004);//illegal_load_f3_111
c(32'h9f7bd783,26'h0400441);//lhu
c(32'h813adce3,26'h0800c10);//bge
c(32'h41d49693,26'h1c00004);//illegal_slli_f7_0100000
c(32'hd4eb5c03,26'h0400441);//lhu
c(32'h513c6914,26'h1c00004);//illegal_compressed_(bits_1:0_!=_11)
c(32'h1f8e8b23,26'h0480408);//sb
c(32'hf9cbed83,26'h1c00004);//illegal_load_f3_110
c(32'hc1b0a573,26'h18000c1);//csrrs
c(32'h00033c33,26'h0012001);//sltu
c(32'h1589cb93,26'h0008401);//xori
c(32'hecb84263,26'h0800c10);//blt
c(32'h054eada3,26'h0480408);//sw
c(32'h000000f3,26'h1c00004);//illegal_ecall_with_rd
c(32'h03ea4933,26'h1c00004);//illegal_div_(M_not_Zmmul)
c(32'h03fde1b3,26'h1c00004);//illegal_rem_(M_not_Zmmul)
c(32'he255ac97,26'h0000c19);//auipc
c(32'hae2d14f3,26'h18000c1);//csrrw
c(32'hf1b2a593,26'h0010401);//slti
c(32'h03ea8033,26'h1000101);//mul
c(32'h10200073,26'h1c00004);//illegal_sret
c(32'h00200073,26'h1c00004);//illegal_uret
c(32'h01bd52b3,26'h000c001);//srl
c(32'hc5b2e6c0,26'h1c00004);//illegal_compressed_(bits_1:0_!=_11)
c(32'h01ddf3b3,26'h0004001);//and
c(32'h10500073,26'h1d80000);//wfi
    c(32'h4134c8b3,26'h001e001);//xnor (was illegal_xor_f7_0100000, now legal with B)
c(32'h02564633,26'h1c00004);//illegal_div_(M_not_Zmmul)
c(32'h00100073,26'h1c80000);//ebreak
c(32'hb6f533f3,26'h18000c1);//csrrc
c(32'h61656313,26'h0006401);//ori
c(32'h04ee8b33,26'h1c00004);//illegal_add_f7_0000010
c(32'h031a00b3,26'h1000101);//mul
c(32'h01bd9d8b,26'h1c00004);//illegal_custom-0_other_f3
c(32'h30200073,26'h1d00000);//mret
c(32'h95e08a93,26'h0000401);//addi
c(32'h0b40f903,26'h1c00004);//illegal_load_f3_111
c(32'hcb14d773,26'h18000c3);//csrrwi
c(32'hdd9e2783,26'h0400441);//lw
c(32'he0522e23,26'h0480408);//sw
c(32'h00100073,26'h1c80000);//ebreak
c(32'h0189d5b3,26'h000c001);//srl
c(32'h00e55a13,26'h000c401);//srli
c(32'h8fd9cd03,26'h0400441);//lbu
c(32'h6bad6b97,26'h0000c19);//auipc
c(32'h41e80cb3,26'h0002001);//sub
c(32'h013d7a33,26'h0004001);//and
c(32'ha8603793,26'h0012401);//sltiu
c(32'hec1b9e67,26'h1c00004);//illegal_jalr_f3_001
c(32'h7dabe96f,26'h0c00ca1);//jal
c(32'h55686993,26'h0006401);//ori
c(32'h02ef2ab3,26'h1000101);//mulhsu
c(32'h30154d13,26'h0008401);//xori
c(32'h9dc9ac03,26'h0400441);//lw
c(32'h000000f3,26'h1c00004);//illegal_ecall_with_rd
c(32'h00100073,26'h1c80000);//ebreak
c(32'h3dba08e3,26'h0800c10);//beq
c(32'h7d9cdf03,26'h0400441);//lhu
c(32'h3a3a1e03,26'h0400441);//lh
c(32'h400aa22f,26'h0607869);//amoor.w
c(32'h01f39793,26'h000a401);//slli
c(32'h8d912813,26'h0010401);//slti
c(32'h57b5fee3,26'h0800c10);//bgeu
c(32'h8f2c5b03,26'h0400441);//lhu
c(32'h10500073,26'h1d80000);//wfi
c(32'h3c76d583,26'h0400441);//lhu
c(32'h4cf71bf3,26'h18000c1);//csrrw
c(32'he3529ef3,26'h18000c1);//csrrw
c(32'h30200073,26'h1d00000);//mret
c(32'h51bdb9e3,26'h1c00004);//illegal_branch_f3_011
c(32'h741d1f67,26'h1c00004);//illegal_jalr_f3_001
c(32'h8af0ac93,26'h0010401);//slti
c(32'h41c85493,26'h000e401);//srai
c(32'h00c29c8b,26'h1c00004);//illegal_custom-0_other_f3
c(32'h026098b3,26'h1000101);//mulh
c(32'h035be633,26'h1c00004);//illegal_rem_(M_not_Zmmul)
c(32'ha2c30d23,26'h0480408);//sb
c(32'hf5bec163,26'h0800c10);//blt
c(32'hc84f7003,26'h1c00004);//illegal_load_f3_111
c(32'hc48b0bab,26'h1c00004);//illegal_custom-1
c(32'h15e4ec13,26'h0006401);//ori
c(32'h573a3193,26'h0012401);//sltiu
c(32'h2e7da223,26'h0480408);//sw
c(32'hcb914593,26'h0008401);//xori
c(32'h10200073,26'h1c00004);//illegal_sret
c(32'h00000000,26'h1c00004);//illegal_all_zeros
c(32'h4093d893,26'h000e401);//srai
c(32'h09df1b0f,26'h1e00000);//fence.i (now a NOP, was illegal)
c(32'h01d489b3,26'h0000001);//add
c(32'h04a17273,26'h18000c3);//csrrci
c(32'h3be5bd63,26'h1c00004);//illegal_branch_f3_011
c(32'h0333d213,26'h1c00004);//illegal_srli_f7_0000001
c(32'h005ea5af,26'h0601869);//amoadd.w
c(32'hcfe57093,26'h0004401);//andi
c(32'h033441b3,26'h1c00004);//illegal_div_(M_not_Zmmul)
c(32'hb6f34093,26'h0008401);//xori
c(32'h02c0ea33,26'h1c00004);//illegal_rem_(M_not_Zmmul)
c(32'h0c0942e3,26'h0800c10);//blt
c(32'h400a2d2f,26'h0607869);//amoor.w
c(32'h05880f33,26'h1c00004);//illegal_add_f7_0000010
c(32'h398fa6f3,26'h18000c1);//csrrs
c(32'h4002a12f,26'h0607869);//amoor.w
c(32'he8634223,26'h1c00004);//illegal_store_f3_100
c(32'h4008aeaf,26'h0607869);//amoor.w
c(32'h012b71b3,26'h0004001);//and
c(32'h62eeef73,26'h18000c3);//csrrsi
c(32'h020314b3,26'h1000101);//mulh
c(32'h011b24b3,26'h0010001);//slt
c(32'hf07dfb13,26'h0004401);//andi
c(32'h4190da93,26'h000e401);//srai
c(32'hffffffff,26'h1c00004);//illegal_all_ones
c(32'h8b29c42b,26'h1c00004);//illegal_custom-1
c(32'h0041bb33,26'h0012001);//sltu
c(32'h30200073,26'h1d00000);//mret
c(32'h9cc09683,26'h0400441);//lh
c(32'hf73fed63,26'h0800c10);//bltu
c(32'h02494db3,26'h1c00004);//illegal_div_(M_not_Zmmul)
c(32'h00bc940b,26'h1c00004);//illegal_custom-0_other_f3
c(32'h98d98093,26'h0000401);//addi
c(32'h40835833,26'h000e001);//sra
c(32'h8886e993,26'h0006401);//ori
c(32'h0096cdb3,26'h0008001);//xor
c(32'h7ec1db63,26'h0800c10);//bge
c(32'hd1651303,26'h0400441);//lh
c(32'hc14862f3,26'h18000c3);//csrrsi
c(32'h970377e3,26'h0800c10);//bgeu
c(32'h6bdddc03,26'h0400441);//lhu
c(32'h2c16bdf3,26'h18000c1);//csrrc
c(32'h01c2a633,26'h0010001);//slt
c(32'h130467e3,26'h0800c10);//bltu
c(32'h8cb11b63,26'h0800c10);//bne
c(32'hbce14a83,26'h0400441);//lbu
c(32'hf4089e03,26'h0400441);//lh
c(32'h00f0e9b3,26'h0006001);//or
c(32'h30200073,26'h1d00000);//mret
c(32'h421da363,26'h1c00004);//illegal_branch_f3_010
c(32'h00000073,26'h1c00000);//ecall
c(32'h00108073,26'h1c00004);//illegal_ebreak_with_rs1
c(32'h412edc93,26'h000e401);//srai
c(32'h29f0f393,26'h0004401);//andi
    c(32'h40444933,26'h001e001);//xnor (was illegal_xor_f7_0100000, now legal with B)
c(32'h83560ba3,26'h0480408);//sb
c(32'hc50afd83,26'h1c00004);//illegal_load_f3_111
c(32'h00200073,26'h1c00004);//illegal_uret
c(32'h1540f863,26'h0800c10);//bgeu
c(32'h017c860b,26'h1400141);//crc
c(32'h78391a03,26'h0400441);//lh
c(32'h00170433,26'h0000001);//add
c(32'h00000073,26'h1c00000);//ecall
c(32'h1da2bb73,26'h18000c1);//csrrc
c(32'h00108073,26'h1c00004);//illegal_ebreak_with_rs1
c(32'h162b17a3,26'h0480408);//sh
c(32'h0249bf33,26'h1000101);//mulhu
c(32'h018b968b,26'h1c00004);//illegal_custom-0_other_f3
c(32'h00d44533,26'h0008001);//xor
c(32'h40d958b3,26'h000e001);//sra
c(32'h030d4233,26'h1c00004);//illegal_div_(M_not_Zmmul)
c(32'h004cc133,26'h0008001);//xor
c(32'hc0e422a3,26'h0480408);//sw
c(32'h0001e333,26'h0006001);//or
c(32'h46df2d13,26'h0010401);//slti
c(32'h37f39e63,26'h0800c10);//bne
c(32'h0094848b,26'h1400141);//crc
c(32'h03dc5213,26'h1c00004);//illegal_srli_f7_0000001
c(32'h00200073,26'h1c00004);//illegal_uret
c(32'h00b36a33,26'h0006001);//or
c(32'h407a5893,26'h000e401);//srai
c(32'h01bada13,26'h000c401);//srli
c(32'h4002a3af,26'h0607869);//amoor.w
c(32'h03585293,26'h1c00004);//illegal_srli_f7_0000001
c(32'hef6f32f3,26'h18000c1);//csrrc
c(32'h04bb8f33,26'h1c00004);//illegal_add_f7_0000010
c(32'h30a19d67,26'h1c00004);//illegal_jalr_f3_001
c(32'h17a0eb63,26'h0800c10);//bltu
c(32'h03f68db3,26'h1000101);//mul
c(32'hccd32703,26'h0400441);//lw
c(32'h6091ea73,26'h18000c3);//csrrsi
c(32'hacc5d563,26'h0800c10);//bge
c(32'hf522c510,26'h1c00004);//illegal_compressed_(bits_1:0_!=_11)
c(32'h00f3a133,26'h0010001);//slt
c(32'hf2068c0f,26'h1e00000);//fence
c(32'h230e40a3,26'h1c00004);//illegal_store_f3_100
c(32'hb1e72be3,26'h1c00004);//illegal_branch_f3_010
c(32'h00c8a5af,26'h0601869);//amoadd.w
c(32'h034abbb3,26'h1000101);//mulhu
c(32'h000000f3,26'h1c00004);//illegal_ecall_with_rd
c(32'ha59dee83,26'h1c00004);//illegal_load_f3_110
c(32'ha50ca683,26'h0400441);//lw
c(32'hc45d80e3,26'h0800c10);//beq
c(32'h92916c93,26'h0006401);//ori
c(32'h760eeb73,26'h18000c3);//csrrsi
c(32'h2cf9c103,26'h0400441);//lbu
c(32'h7f71ae23,26'h0480408);//sw
c(32'h86975003,26'h0400441);//lhu
c(32'h79bb2323,26'h0480408);//sw
c(32'h590b0c67,26'h0c80481);//jalr
c(32'h025a3fb3,26'h1000101);//mulhu
c(32'h39b6988f,26'h1e00000);//fence.i (now a NOP, was illegal)
c(32'h016e9b13,26'h000a401);//slli
c(32'hf9e07f13,26'h0004401);//andi
c(32'h019f83b3,26'h0000001);//add
c(32'hae51c983,26'h0400441);//lbu
c(32'hbf1070e3,26'h0800c10);//bgeu
c(32'h10500073,26'h1d80000);//wfi
c(32'h47656ee3,26'h0800c10);//bltu
c(32'h4304cdcc,26'h1c00004);//illegal_compressed_(bits_1:0_!=_11)
c(32'h406dd533,26'h000e001);//sra
c(32'h00e729af,26'h0601869);//amoadd.w
c(32'h39c94b03,26'h0400441);//lbu
c(32'h02f6bdb3,26'h1000101);//mulhu
c(32'h41655b33,26'h000e001);//sra
c(32'h3ce3fc63,26'h0800c10);//bgeu
c(32'h41e48f33,26'h0002001);//sub
c(32'h98c63eab,26'h1c00004);//illegal_custom-1
c(32'hbc264983,26'h0400441);//lbu
c(32'h41100133,26'h0002001);//sub
c(32'h8bc368f3,26'h18000c3);//csrrsi
c(32'hdc28ffb7,26'h0001419);//lui
c(32'h0028a92f,26'h0601869);//amoadd.w
c(32'h80d622f3,26'h18000c1);//csrrs
c(32'h1de68ca3,26'h0480408);//sb
c(32'h30200073,26'h1d00000);//mret
c(32'h022b6fb3,26'h1c00004);//illegal_rem_(M_not_Zmmul)
c(32'h3fc58e0f,26'h1e00000);//fence
c(32'h00000000,26'h1c00004);//illegal_all_zeros
c(32'h66678a0f,26'h1e00000);//fence
c(32'h1667d163,26'h0800c10);//bge
c(32'he0a7f9e3,26'h0800c10);//bgeu
c(32'h00000073,26'h1c00000);//ecall
c(32'h025d1433,26'h1000101);//mulh
c(32'h8306d037,26'h0001419);//lui
c(32'hf35b4d13,26'h0008401);//xori
c(32'h00100073,26'h1c80000);//ebreak
c(32'h00521293,26'h000a401);//slli
c(32'h8bf84413,26'h0008401);//xori
c(32'h0119858b,26'h1400141);//crc
c(32'he2b547e3,26'h0800c10);//blt
c(32'h00200073,26'h1c00004);//illegal_uret
c(32'h13f735a3,26'h1c00004);//illegal_store_f3_011
c(32'h34c6b1a3,26'h1c00004);//illegal_store_f3_011
c(32'h030c3333,26'h1000101);//mulhu
c(32'h4177ade3,26'h1c00004);//illegal_branch_f3_010
c(32'h03180433,26'h1000101);//mul
c(32'hc6642593,26'h0010401);//slti
c(32'h09840b13,26'h0000401);//addi
c(32'h275fc013,26'h0008401);//xori
c(32'h03bb6c03,26'h1c00004);//illegal_load_f3_110
c(32'h01a52433,26'h0010001);//slt
c(32'h00108073,26'h1c00004);//illegal_ebreak_with_rs1
c(32'h000000f3,26'h1c00004);//illegal_ecall_with_rd
c(32'h01bf8cb3,26'h0000001);//add
c(32'h307dd0f3,26'h18000c3);//csrrwi
c(32'h901b86e3,26'h0800c10);//beq
c(32'h96220563,26'h0800c10);//beq
c(32'hf4f64f63,26'h0800c10);//blt
c(32'h49830e67,26'h0c80481);//jalr
c(32'h34604963,26'h0800c10);//blt
c(32'h036a81b3,26'h1000101);//mul
c(32'h00736b33,26'h0006001);//or
c(32'h00000000,26'h1c00004);//illegal_all_zeros
c(32'h9293deef,26'h0c00ca1);//jal
c(32'h007b1f13,26'h000a401);//slli
c(32'h01881993,26'h000a401);//slli
c(32'hf480138f,26'h1e00000);//fence.i (now a NOP, was illegal)
c(32'h8a896b13,26'h0006401);//ori
c(32'h4fb3b783,26'h1c00004);//illegal_load_f3_011
c(32'h013d3c33,26'h0012001);//sltu
c(32'h32818393,26'h0000401);//addi
c(32'ha4c31623,26'h0480408);//sh
c(32'h91cc6b03,26'h1c00004);//illegal_load_f3_110
c(32'h01fcda13,26'h000c401);//srli
c(32'h035b2a33,26'h1000101);//mulhsu
c(32'h031ca9b3,26'h1000101);//mulhsu
c(32'hfc769e8f,26'h1e00000);//fence.i (now a NOP, was illegal)
c(32'h01b0f933,26'h0004001);//and
c(32'h02686fb3,26'h1c00004);//illegal_rem_(M_not_Zmmul)
    c(32'h41dcc333,26'h001e001);//xnor (was illegal_xor_f7_0100000, now legal with B)
c(32'h0cbbbea3,26'h1c00004);//illegal_store_f3_011
c(32'hffffffff,26'h1c00004);//illegal_all_ones
    c(32'h403b4733,26'h001e001);//xnor (was illegal_xor_f7_0100000, now legal with B)
c(32'h5b99b803,26'h1c00004);//illegal_load_f3_011
c(32'h10200073,26'h1c00004);//illegal_sret
c(32'h41b8da93,26'h000e401);//srai
c(32'h96538303,26'h0400441);//lb
c(32'hb27a3383,26'h1c00004);//illegal_load_f3_011
c(32'h00108073,26'h1c00004);//illegal_ebreak_with_rs1
c(32'h8a51f383,26'h1c00004);//illegal_load_f3_111
c(32'h01a49e33,26'h000a001);//sll
c(32'h9835f9e3,26'h0800c10);//bgeu
c(32'h03dd5c63,26'h0800c10);//bge
c(32'h01fe9fb3,26'h000a001);//sll
c(32'h71b90483,26'h0400441);//lb
c(32'ha3b51ce7,26'h1c00004);//illegal_jalr_f3_001
c(32'h9ba14a2b,26'h1c00004);//illegal_custom-1
c(32'h398a2503,26'h0400441);//lw
c(32'habbafb63,26'h0800c10);//bgeu
c(32'hbd0b6d2b,26'h1c00004);//illegal_custom-1
c(32'hc0a3faf3,26'h18000c3);//csrrci
c(32'hb89dbef3,26'h18000c1);//csrrc
c(32'h01026033,26'h0006001);//or
c(32'h008e850b,26'h1400141);//crc
c(32'hd2af64e3,26'h0800c10);//bltu
c(32'h037cd213,26'h1c00004);//illegal_srli_f7_0000001
c(32'h02d519b3,26'h1000101);//mulh
c(32'h03175613,26'h1c00004);//illegal_srli_f7_0000001
c(32'h009e5413,26'h000c401);//srli
c(32'h015ec733,26'h0008001);//xor
c(32'hcd331d63,26'h0800c10);//bne
c(32'h6a5c0c13,26'h0000401);//addi
c(32'h3d4d0713,26'h0000401);//addi
c(32'h00489fb3,26'h000a001);//sll
c(32'h02ff8a67,26'h0c80481);//jalr
c(32'h00000073,26'h1c00000);//ecall
c(32'h6c3da673,26'h18000c1);//csrrs
c(32'h3ca55663,26'h0800c10);//bge
c(32'h000000f3,26'h1c00004);//illegal_ecall_with_rd
c(32'hb52e3503,26'h1c00004);//illegal_load_f3_011
c(32'h224c7613,26'h0004401);//andi
c(32'h78f4cf73,26'h1c00004);//illegal_csr_f3_100
c(32'h20734d23,26'h1c00004);//illegal_store_f3_100
c(32'h00100073,26'h1c80000);//ebreak
c(32'h10500073,26'h1d80000);//wfi
c(32'h06c37cf3,26'h18000c3);//csrrci
c(32'h00000073,26'h1c00000);//ecall
c(32'h02c4a9e3,26'h1c00004);//illegal_branch_f3_010
c(32'h2b1248e3,26'h0800c10);//blt
c(32'hffe20ae7,26'h0c80481);//jalr
c(32'h03571eb3,26'h1000101);//mulh
c(32'h41451913,26'h1c00004);//illegal_slli_f7_0100000
c(32'h03958033,26'h1000101);//mul
c(32'he98b92e3,26'h0800c10);//bne
c(32'hff61ad23,26'h0480408);//sw
c(32'h7eb3e463,26'h0800c10);//bltu
c(32'h403e1d03,26'h0400441);//lh
c(32'h5f552df3,26'h18000c1);//csrrs
c(32'hb469dd34,26'h1c00004);//illegal_compressed_(bits_1:0_!=_11)
c(32'h17857873,26'h18000c3);//csrrci
c(32'h01dfdd33,26'h000c001);//srl
c(32'h3ab3c223,26'h1c00004);//illegal_store_f3_100
c(32'h1beb2563,26'h1c00004);//illegal_branch_f3_010
c(32'he6196913,26'h0006401);//ori
c(32'h00faa2af,26'h0601869);//amoadd.w
c(32'h11440003,26'h0400441);//lb
c(32'hc07518e3,26'h0800c10);//bne
c(32'h000000f3,26'h1c00004);//illegal_ecall_with_rd
    c(32'h40d9c3b3,26'h001e001);//xnor (was illegal_xor_f7_0100000, now legal with B)
c(32'h40131613,26'h1c00004);//illegal_slli_f7_0100000
c(32'h0160b0b3,26'h0012001);//sltu
c(32'h61900e03,26'h0400441);//lb
c(32'hb794f9f3,26'h18000c3);//csrrci
c(32'h92a670ab,26'h1c00004);//illegal_custom-1
c(32'h41a5d0b3,26'h000e001);//sra
c(32'hc8d40963,26'h0800c10);//beq
c(32'h3a7cdee3,26'h0800c10);//bge
c(32'h99dd2517,26'h0000c19);//auipc
c(32'h30200073,26'h1d00000);//mret
c(32'h00d75033,26'h000c001);//srl
c(32'h8a70f4f3,26'h18000c3);//csrrci
c(32'h01e0c433,26'h0008001);//xor
c(32'h41b61893,26'h1c00004);//illegal_slli_f7_0100000
c(32'h02d1bd33,26'h1000101);//mulhu
c(32'h29838393,26'h0000401);//addi
c(32'h5beebe93,26'h0012401);//sltiu
c(32'h02de98b3,26'h1000101);//mulh
c(32'h6743cb73,26'h1c00004);//illegal_csr_f3_100
c(32'h9b7f0383,26'h0400441);//lb
c(32'hafca65e3,26'h0800c10);//bltu
c(32'h40c13863,26'h1c00004);//illegal_branch_f3_011
c(32'h5a582af3,26'h18000c1);//csrrs
c(32'h000a2fb3,26'h0010001);//slt
c(32'h8c7f4993,26'h0008401);//xori
c(32'h41231413,26'h1c00004);//illegal_slli_f7_0100000
c(32'h409e8fb3,26'h0002001);//sub
c(32'hc4fe1983,26'h0400441);//lh
c(32'hffffffff,26'h1c00004);//illegal_all_ones
c(32'h7871b713,26'h0012401);//sltiu
c(32'h00763a83,26'h1c00004);//illegal_load_f3_011
c(32'hd54527f3,26'h18000c1);//csrrs
c(32'h10500073,26'h1d80000);//wfi
c(32'h01f31213,26'h000a401);//slli
c(32'h00c5c133,26'h0008001);//xor
c(32'he5ea7473,26'h18000c3);//csrrci
c(32'h02b235b3,26'h1000101);//mulhu
c(32'h00200073,26'h1c00004);//illegal_uret
c(32'h3c2a09a3,26'h0480408);//sb
c(32'h01b11933,26'h000a001);//sll
c(32'h01f9d813,26'h000c401);//srli
c(32'h6cb40b13,26'h0000401);//addi
c(32'h03e82fb3,26'h1000101);//mulhsu
c(32'h0086888b,26'h1400141);//crc
c(32'h35dc8867,26'h0c80481);//jalr
c(32'hdfcf9aa3,26'h0480408);//sh
c(32'h00000073,26'h1c00000);//ecall
c(32'h8fc8ba93,26'h0012401);//sltiu
c(32'h00d49793,26'h000a401);//slli
c(32'hffffffff,26'h1c00004);//illegal_all_ones
c(32'hdb2bb6f3,26'h18000c1);//csrrc
c(32'h03d62bb3,26'h1000101);//mulhsu
c(32'h8e42de63,26'h0800c10);//bge
c(32'he5121497,26'h0000c19);//auipc
c(32'h498bdcf3,26'h18000c3);//csrrwi
c(32'h0aa66513,26'h0006401);//ori
c(32'h01731633,26'h000a001);//sll
c(32'h6b310f8f,26'h1e00000);//fence
c(32'hc17e6a03,26'h1c00004);//illegal_load_f3_110
c(32'h10500073,26'h1d80000);//wfi
c(32'h020bd293,26'h1c00004);//illegal_srli_f7_0000001
c(32'h01ea39b3,26'h0012001);//sltu
c(32'h00872f33,26'h0010001);//slt
c(32'hffffffff,26'h1c00004);//illegal_all_ones
c(32'h035d0f33,26'h1000101);//mul
c(32'h008922b3,26'h0010001);//slt
c(32'h41c49013,26'h1c00004);//illegal_slli_f7_0100000
c(32'h871e6373,26'h18000c3);//csrrsi
c(32'h01c81e33,26'h000a001);//sll
c(32'h006c62e3,26'h0800c10);//bltu
c(32'h8c04d8f3,26'h18000c3);//csrrwi
c(32'h00963c33,26'h0012001);//sltu
c(32'heec22d63,26'h1c00004);//illegal_branch_f3_010
c(32'h16f90967,26'h0c80481);//jalr
c(32'h027f5ef3,26'h18000c3);//csrrwi
c(32'hffffffff,26'h1c00004);//illegal_all_ones
c(32'h01126933,26'h0006001);//or
c(32'h36992c83,26'h0400441);//lw
c(32'h01dd82b3,26'h0000001);//add
c(32'h4bf162f3,26'h18000c3);//csrrsi
c(32'h86feb963,26'h1c00004);//illegal_branch_f3_011
c(32'h527e878f,26'h1e00000);//fence
c(32'h014ef133,26'h0004001);//and
c(32'h0078d333,26'h000c001);//srl
c(32'h5a7503e3,26'h0800c10);//beq
c(32'h9ce98483,26'h0400441);//lb
c(32'h10500073,26'h1d80000);//wfi
c(32'h405edab3,26'h000e001);//sra
c(32'hcf421c03,26'h0400441);//lh
c(32'h972c0f0f,26'h1e00000);//fence
c(32'hf83b5ef3,26'h18000c3);//csrrwi
c(32'h07f28323,26'h0480408);//sb
c(32'h00eb5b13,26'h000c401);//srli
c(32'h9bdc6303,26'h1c00004);//illegal_load_f3_110
c(32'h39292d17,26'h0000c19);//auipc
c(32'hf7e9be73,26'h18000c1);//csrrc
c(32'he66a14f3,26'h18000c1);//csrrw
c(32'h263e1ea3,26'h0480408);//sh
c(32'ha93abc83,26'h1c00004);//illegal_load_f3_011
c(32'h30438f0f,26'h1e00000);//fence
c(32'hdd10d303,26'h0400441);//lhu
c(32'h00000000,26'h1c00004);//illegal_all_zeros
c(32'h7d5ca428,26'h1c00004);//illegal_compressed_(bits_1:0_!=_11)
c(32'h41760833,26'h0002001);//sub
c(32'haa1f0503,26'h0400441);//lb
c(32'h8aa84b73,26'h1c00004);//illegal_csr_f3_100
c(32'h00c9958b,26'h1c00004);//illegal_custom-0_other_f3
c(32'hae049d73,26'h18000c1);//csrrw
c(32'h02d0beb3,26'h1000101);//mulhu
c(32'h01ca33b3,26'h0012001);//sltu
c(32'hea183023,26'h1c00004);//illegal_store_f3_011
c(32'h40e38eb3,26'h0002001);//sub
c(32'hc4a334ef,26'h0c00ca1);//jal
c(32'h4fc498e7,26'h1c00004);//illegal_jalr_f3_001
c(32'hcc2cc2f3,26'h1c00004);//illegal_csr_f3_100
c(32'h10500073,26'h1d80000);//wfi
c(32'hf3532da3,26'h0480408);//sw
c(32'h40d3d8b3,26'h000e001);//sra
c(32'h41175a93,26'h000e401);//srai
c(32'hc1a94d23,26'h1c00004);//illegal_store_f3_100
c(32'h00b65e93,26'h000c401);//srli
c(32'h014e9333,26'h000a001);//sll
c(32'he308db73,26'h18000c3);//csrrwi
c(32'h0081810b,26'h1400141);//crc
c(32'hbc4b7803,26'h1c00004);//illegal_load_f3_111
c(32'h41b60933,26'h0002001);//sub
c(32'ha42f90f3,26'h18000c1);//csrrw
c(32'h2b7dc403,26'h0400441);//lbu
c(32'h01a86d33,26'h0006001);//or
c(32'h03a115b3,26'h1000101);//mulh
c(32'hf513980f,26'h1e00000);//fence.i (now a NOP, was illegal)
c(32'h83d07b93,26'h0004401);//andi
c(32'hf38b2fb7,26'h0001419);//lui
c(32'h04c803b3,26'h1c00004);//illegal_add_f7_0000010
c(32'h51c9bc37,26'h0001419);//lui
c(32'h019a76b3,26'h0004001);//and
c(32'h32519863,26'h0800c10);//bne
c(32'h80a4df37,26'h0001419);//lui
c(32'h2dfa7493,26'h0004401);//andi
c(32'h69d836e3,26'h1c00004);//illegal_branch_f3_011
c(32'h00a283e7,26'h0c80481);//jalr
c(32'h013d990b,26'h1c00004);//illegal_custom-0_other_f3
c(32'h048504b3,26'h1c00004);//illegal_add_f7_0000010
c(32'h3a60a093,26'h0010401);//slti
c(32'h97116273,26'h18000c3);//csrrsi
c(32'h438a2413,26'h0010401);//slti
c(32'h8e7aa697,26'h0000c19);//auipc
c(32'h022703b3,26'h1000101);//mul
c(32'ha5aec7b7,26'h0001419);//lui
c(32'h0165d833,26'h000c001);//srl
c(32'h014f5e33,26'h000c001);//srl
c(32'h68580083,26'h0400441);//lb
c(32'he0f6b673,26'h18000c1);//csrrc
c(32'ha09d1323,26'h0480408);//sh
c(32'hbaf10ee3,26'h0800c10);//beq
c(32'h01787c33,26'h0004001);//and
c(32'h00bc48b3,26'h0008001);//xor
c(32'ha8a49ea3,26'h0480408);//sh
c(32'he042b863,26'h1c00004);//illegal_branch_f3_011
c(32'h01456833,26'h0006001);//or
c(32'h1a61b923,26'h1c00004);//illegal_store_f3_011
c(32'h05760633,26'h1c00004);//illegal_add_f7_0000010
c(32'h1e279d8f,26'h1e00000);//fence.i (now a NOP, was illegal)
c(32'h751c83e3,26'h0800c10);//beq
c(32'h010d0f33,26'h0000001);//add
c(32'h03f420b3,26'h1000101);//mulhsu
c(32'h001b8bb3,26'h0000001);//add
c(32'hffbc4123,26'h1c00004);//illegal_store_f3_100
c(32'hb1982b03,26'h0400441);//lw
c(32'h00330db3,26'h0000001);//add
c(32'h2fc195f3,26'h18000c1);//csrrw
c(32'h03eba833,26'h1000101);//mulhsu
c(32'h03aae733,26'h1c00004);//illegal_rem_(M_not_Zmmul)
c(32'h104bf993,26'h0004401);//andi
c(32'h03482133,26'h1000101);//mulhsu
c(32'h00200073,26'h1c00004);//illegal_uret
c(32'h42fc39a3,26'h1c00004);//illegal_store_f3_011
c(32'h015973b3,26'h0004001);//and
c(32'h8c3d5f6f,26'h0c00ca1);//jal
c(32'h00bd9f33,26'h000a001);//sll
c(32'h0200ca33,26'h1c00004);//illegal_div_(M_not_Zmmul)
c(32'hc6cd75ef,26'h0c00ca1);//jal
c(32'hd7a7a3ef,26'h0c00ca1);//jal
c(32'hdc763b93,26'h0012401);//sltiu
c(32'h66a017e3,26'h0800c10);//bne
c(32'h413f0cb3,26'h0002001);//sub
c(32'hc88b286f,26'h0c00ca1);//jal
c(32'h400c2daf,26'h0607869);//amoor.w
c(32'h01feb533,26'h0012001);//sltu
c(32'h1e7ea437,26'h0001419);//lui
c(32'hf3f49237,26'h0001419);//lui
c(32'h982593a3,26'h0480408);//sh
c(32'h62942a83,26'h0400441);//lw
c(32'h4061db33,26'h000e001);//sra
c(32'hff550da3,26'h0480408);//sb
c(32'h41aad313,26'h000e401);//srai
c(32'h1a466897,26'h0000c19);//auipc
c(32'he5c00323,26'h0480408);//sb
c(32'h00000000,26'h1c00004);//illegal_all_zeros
c(32'h00000073,26'h1c00000);//ecall
c(32'hadd4bc93,26'h0012401);//sltiu
c(32'h00000000,26'h1c00004);//illegal_all_zeros
c(32'h003e4633,26'h0008001);//xor
c(32'h00108073,26'h1c00004);//illegal_ebreak_with_rs1
c(32'hb7419267,26'h1c00004);//illegal_jalr_f3_001
c(32'h00100073,26'h1c80000);//ebreak
    c(32'h411f4133,26'h001e001);//xnor (was illegal_xor_f7_0100000, now legal with B)
c(32'h00100073,26'h1c80000);//ebreak
c(32'h01ac5693,26'h000c401);//srli
c(32'h30200073,26'h1d00000);//mret
c(32'h9f199517,26'h0000c19);//auipc
c(32'h00000073,26'h1c00000);//ecall
c(32'hf54f77f3,26'h18000c3);//csrrci
c(32'hb6f11f73,26'h18000c1);//csrrw
c(32'h41551163,26'h0800c10);//bne
c(32'h9e214f63,26'h0800c10);//blt
c(32'h7cf45373,26'h18000c3);//csrrwi
c(32'hb50bb713,26'h0012401);//sltiu
c(32'h10200073,26'h1c00004);//illegal_sret
c(32'h0002a033,26'h0010001);//slt
c(32'he3982493,26'h0010401);//slti
c(32'h00100073,26'h1c80000);//ebreak

    /* A extension */
    c(32'h0d91a22f,26'h0619869);//amoswap.w
    c(32'h0236a12f,26'h0601869);//amoadd.w
    c(32'h23a227af,26'h0609869);//amoxor.w
    c(32'h6233a72f,26'h0605869);//amoand.w
    c(32'h4237212f,26'h0607869);//amoor.w
    c(32'h83a4a3af,26'h0621869);//amomin.w
    c(32'ha4662baf,26'h0623869);//amomax.w
    c(32'hc036afaf,26'h0625869);//amominu.w
    c(32'he7deabaf,26'h0627869);//amomaxu.w
    c(32'h1405a7af,26'h0500469);//lr.w
    c(32'h1bfaae2f,26'h05805a9);//sc.w
    c(32'h0c7d252f,26'h0619869);//amoswap.w
    c(32'h05fd212f,26'h0601869);//amoadd.w
    c(32'h235b2faf,26'h0609869);//amoxor.w
    c(32'h6458af2f,26'h0605869);//amoand.w
    c(32'h413e292f,26'h0607869);//amoor.w
    c(32'h861eab2f,26'h0621869);//amomin.w
    c(32'ha1f1a6af,26'h0623869);//amomax.w
    c(32'hc4fcacaf,26'h0625869);//amominu.w
    c(32'he4ae2caf,26'h0627869);//amomaxu.w
    c(32'h140da8af,26'h0500469);//lr.w
    c(32'h1f8724af,26'h05805a9);//sc.w
    c(32'h0897272f,26'h0619869);//amoswap.w
    c(32'h02b8292f,26'h0601869);//amoadd.w
    c(32'h21abaa2f,26'h0609869);//amoxor.w
    c(32'h61dcacaf,26'h0605869);//amoand.w
    c(32'h466f2caf,26'h0607869);//amoor.w
    c(32'h8046ae2f,26'h0621869);//amomin.w
    c(32'ha151a32f,26'h0623869);//amomax.w
    c(32'hc06ba0af,26'h0625869);//amominu.w
    c(32'he184a82f,26'h0627869);//amomaxu.w
    c(32'h160f23af,26'h0500469);//lr.w
    c(32'h1bdf2f2f,26'h05805a9);//sc.w
    c(32'h0c932aaf,26'h0619869);//amoswap.w
    c(32'h06a0a6af,26'h0601869);//amoadd.w
    c(32'h2419a2af,26'h0609869);//amoxor.w
    c(32'h66ab272f,26'h0605869);//amoand.w
    c(32'h44c7acaf,26'h0607869);//amoor.w
    c(32'h81fb20af,26'h0621869);//amomin.w
    c(32'ha3e8262f,26'h0623869);//amomax.w
    c(32'hc76ba2af,26'h0625869);//amominu.w
    c(32'he0ef262f,26'h0627869);//amomaxu.w
    c(32'h140f202f,26'h0500469);//lr.w
    c(32'h1e53ac2f,26'h05805a9);//sc.w
    c(32'h0abdaaaf,26'h0619869);//amoswap.w
    c(32'h03dca2af,26'h0601869);//amoadd.w
    c(32'h2080a4af,26'h0609869);//amoxor.w
    c(32'h65eb24af,26'h0605869);//amoand.w
    c(32'h4003242f,26'h0607869);//amoor.w
    c(32'h84d0a82f,26'h0621869);//amomin.w
    c(32'ha2fa282f,26'h0623869);//amomax.w
    c(32'hc43b2eaf,26'h0625869);//amominu.w
    c(32'he490ae2f,26'h0627869);//amomaxu.w
    c(32'h1004a5af,26'h0500469);//lr.w
    c(32'h1a71aa2f,26'h05805a9);//sc.w
    c(32'h0c37a62f,26'h0619869);//amoswap.w
    c(32'h046e20af,26'h0601869);//amoadd.w
    c(32'h234628af,26'h0609869);//amoxor.w
    c(32'h66f8262f,26'h0605869);//amoand.w
    c(32'h45a3acaf,26'h0607869);//amoor.w
    c(32'h8647adaf,26'h0621869);//amomin.w
    c(32'ha133a4af,26'h0623869);//amomax.w
    c(32'hc5042eaf,26'h0625869);//amominu.w
    c(32'he19fa52f,26'h0627869);//amomaxu.w
    c(32'h100dacaf,26'h0500469);//lr.w
    c(32'h1ecb2a2f,26'h05805a9);//sc.w
    c(32'h103ba0af,26'h1c00004);//illegal_lr.w_rs2_not_0
    c(32'h01de30af,26'h1c00004);//illegal_amo_funct3_3
    c(32'h7159222f,26'h1c00004);//illegal_amo_funct5
    c(32'h1047232f,26'h1c00004);//illegal_lr.w_rs2_not_0
    c(32'h0108812f,26'h1c00004);//illegal_amo_funct3_0
    c(32'h39142daf,26'h1c00004);//illegal_amo_funct5
    c(32'h11c82caf,26'h1c00004);//illegal_lr.w_rs2_not_0
    c(32'h01fa12af,26'h1c00004);//illegal_amo_funct3_1
    c(32'h8835adaf,26'h1c00004);//illegal_amo_funct5
    c(32'h11d228af,26'h1c00004);//illegal_lr.w_rs2_not_0
    c(32'h005802af,26'h1c00004);//illegal_amo_funct3_0
    c(32'h484823af,26'h1c00004);//illegal_amo_funct5
    /* B extension vectors */
    c(32'h2062a6b3,26'h0036001);//sh1add
    c(32'h2107a533,26'h0036001);//sh1add
    c(32'h20ad2333,26'h0036001);//sh1add
    c(32'h215e2033,26'h0036001);//sh1add
    c(32'h21a52d33,26'h0036001);//sh1add
    c(32'h2127a233,26'h0036001);//sh1add
    c(32'h213d2db3,26'h0036001);//sh1add
    c(32'h206921b3,26'h0036001);//sh1add
    c(32'h215420b3,26'h0036001);//sh1add
    c(32'h20a7adb3,26'h0036001);//sh1add
    c(32'h207aa2b3,26'h0036001);//sh1add
    c(32'h21cf27b3,26'h0036001);//sh1add
    c(32'h215048b3,26'h0038001);//sh2add
    c(32'h2090cc33,26'h0038001);//sh2add
    c(32'h2016ccb3,26'h0038001);//sh2add
    c(32'h21be45b3,26'h0038001);//sh2add
    c(32'h211d42b3,26'h0038001);//sh2add
    c(32'h2135cf33,26'h0038001);//sh2add
    c(32'h20e2c833,26'h0038001);//sh2add
    c(32'h218fc1b3,26'h0038001);//sh2add
    c(32'h21aec0b3,26'h0038001);//sh2add
    c(32'h21aa4933,26'h0038001);//sh2add
    c(32'h2119cb33,26'h0038001);//sh2add
    c(32'h21854ab3,26'h0038001);//sh2add
    c(32'h21ed6133,26'h003a001);//sh3add
    c(32'h2058e833,26'h003a001);//sh3add
    c(32'h2106ec33,26'h003a001);//sh3add
    c(32'h207be4b3,26'h003a001);//sh3add
    c(32'h2113eeb3,26'h003a001);//sh3add
    c(32'h20206e33,26'h003a001);//sh3add
    c(32'h20f3e833,26'h003a001);//sh3add
    c(32'h21a16f33,26'h003a001);//sh3add
    c(32'h20c8e2b3,26'h003a001);//sh3add
    c(32'h2054ebb3,26'h003a001);//sh3add
    c(32'h217ce5b3,26'h003a001);//sh3add
    c(32'h20a2e933,26'h003a001);//sh3add
    c(32'h40b3f133,26'h001a001);//andn
    c(32'h408470b3,26'h001a001);//andn
    c(32'h412f7933,26'h001a001);//andn
    c(32'h406171b3,26'h001a001);//andn
    c(32'h4080fa33,26'h001a001);//andn
    c(32'h40a2fb33,26'h001a001);//andn
    c(32'h41b6f6b3,26'h001a001);//andn
    c(32'h41b77a33,26'h001a001);//andn
    c(32'h41377bb3,26'h001a001);//andn
    c(32'h41647eb3,26'h001a001);//andn
    c(32'h4029fc33,26'h001a001);//andn
    c(32'h416cffb3,26'h001a001);//andn
    c(32'h40d566b3,26'h001c001);//orn
    c(32'h41bd6a33,26'h001c001);//orn
    c(32'h414161b3,26'h001c001);//orn
    c(32'h40af6db3,26'h001c001);//orn
    c(32'h40fbed33,26'h001c001);//orn
    c(32'h41216a33,26'h001c001);//orn
    c(32'h4195ee33,26'h001c001);//orn
    c(32'h401febb3,26'h001c001);//orn
    c(32'h41c5edb3,26'h001c001);//orn
    c(32'h404de633,26'h001c001);//orn
    c(32'h41906eb3,26'h001c001);//orn
    c(32'h40386c33,26'h001c001);//orn
    c(32'h418d4133,26'h001e001);//xnor
    c(32'h40a8cb33,26'h001e001);//xnor
    c(32'h41d244b3,26'h001e001);//xnor
    c(32'h41b243b3,26'h001e001);//xnor
    c(32'h4134cf33,26'h001e001);//xnor
    c(32'h40d0c3b3,26'h001e001);//xnor
    c(32'h413b4633,26'h001e001);//xnor
    c(32'h41b948b3,26'h001e001);//xnor
    c(32'h41594fb3,26'h001e001);//xnor
    c(32'h409740b3,26'h001e001);//xnor
    c(32'h40744233,26'h001e001);//xnor
    c(32'h407849b3,26'h001e001);//xnor
    c(32'h0a22c2b3,26'h0020001);//min
    c(32'h0b014f33,26'h0020001);//min
    c(32'h0a0d48b3,26'h0020001);//min
    c(32'h0a824633,26'h0020001);//min
    c(32'h0bf6c5b3,26'h0020001);//min
    c(32'h0b04c1b3,26'h0020001);//min
    c(32'h0a2c4033,26'h0020001);//min
    c(32'h0a114d33,26'h0020001);//min
    c(32'h0a04c433,26'h0020001);//min
    c(32'h0a0d4b33,26'h0020001);//min
    c(32'h0bd2cfb3,26'h0020001);//min
    c(32'h0a294a33,26'h0020001);//min
    c(32'h0b36d533,26'h0024001);//minu
    c(32'h0aa4d3b3,26'h0024001);//minu
    c(32'h0bb3d433,26'h0024001);//minu
    c(32'h0ad55633,26'h0024001);//minu
    c(32'h0a68d233,26'h0024001);//minu
    c(32'h0bb3d433,26'h0024001);//minu
    c(32'h0ad25b33,26'h0024001);//minu
    c(32'h0a6adc33,26'h0024001);//minu
    c(32'h0b74d7b3,26'h0024001);//minu
    c(32'h0adeddb3,26'h0024001);//minu
    c(32'h0b57d533,26'h0024001);//minu
    c(32'h0a835133,26'h0024001);//minu
    c(32'h0b7264b3,26'h0022001);//max
    c(32'h0bc16133,26'h0022001);//max
    c(32'h0b0561b3,26'h0022001);//max
    c(32'h0bd6eb33,26'h0022001);//max
    c(32'h0a59eab3,26'h0022001);//max
    c(32'h0a6f6db3,26'h0022001);//max
    c(32'h0b8c6cb3,26'h0022001);//max
    c(32'h0a45e0b3,26'h0022001);//max
    c(32'h0b5160b3,26'h0022001);//max
    c(32'h0b5364b3,26'h0022001);//max
    c(32'h0ba4ecb3,26'h0022001);//max
    c(32'h0b1469b3,26'h0022001);//max
    c(32'h0b15fcb3,26'h0026001);//maxu
    c(32'h0a9afcb3,26'h0026001);//maxu
    c(32'h0b3af033,26'h0026001);//maxu
    c(32'h0beff2b3,26'h0026001);//maxu
    c(32'h0ba1fb33,26'h0026001);//maxu
    c(32'h0ab8f2b3,26'h0026001);//maxu
    c(32'h0ae0f3b3,26'h0026001);//maxu
    c(32'h0afdfbb3,26'h0026001);//maxu
    c(32'h0b0872b3,26'h0026001);//maxu
    c(32'h0ab6f633,26'h0026001);//maxu
    c(32'h0b4ff4b3,26'h0026001);//maxu
    c(32'h0b7afd33,26'h0026001);//maxu
    c(32'h603d9733,26'h0028001);//rol
    c(32'h607a1c33,26'h0028001);//rol
    c(32'h60819233,26'h0028001);//rol
    c(32'h607593b3,26'h0028001);//rol
    c(32'h60891db3,26'h0028001);//rol
    c(32'h60651b33,26'h0028001);//rol
    c(32'h612a9bb3,26'h0028001);//rol
    c(32'h61969eb3,26'h0028001);//rol
    c(32'h60a11933,26'h0028001);//rol
    c(32'h619e9133,26'h0028001);//rol
    c(32'h61e41133,26'h0028001);//rol
    c(32'h61cb9033,26'h0028001);//rol
    c(32'h60c4d733,26'h002a001);//ror
    c(32'h60c8d133,26'h002a001);//ror
    c(32'h61f9d3b3,26'h002a001);//ror
    c(32'h6108d033,26'h002a001);//ror
    c(32'h60bf5fb3,26'h002a001);//ror
    c(32'h60cd5db3,26'h002a001);//ror
    c(32'h6186d3b3,26'h002a001);//ror
    c(32'h607d5033,26'h002a001);//ror
    c(32'h6115d8b3,26'h002a001);//ror
    c(32'h60f6d733,26'h002a001);//ror
    c(32'h60c95033,26'h002a001);//ror
    c(32'h60b2dd33,26'h002a001);//ror
    c(32'h28c61d33,26'h003c001);//bset
    c(32'h28469133,26'h003c001);//bset
    c(32'h28b010b3,26'h003c001);//bset
    c(32'h28111bb3,26'h003c001);//bset
    c(32'h29ea1d33,26'h003c001);//bset
    c(32'h291712b3,26'h003c001);//bset
    c(32'h280411b3,26'h003c001);//bset
    c(32'h28c19333,26'h003c001);//bset
    c(32'h28f29333,26'h003c001);//bset
    c(32'h29c29433,26'h003c001);//bset
    c(32'h29ff98b3,26'h003c001);//bset
    c(32'h28a11133,26'h003c001);//bset
    c(32'h49ea1033,26'h003e001);//bclr
    c(32'h48fc9033,26'h003e001);//bclr
    c(32'h49511a33,26'h003e001);//bclr
    c(32'h497f95b3,26'h003e001);//bclr
    c(32'h492692b3,26'h003e001);//bclr
    c(32'h49299a33,26'h003e001);//bclr
    c(32'h48fd1733,26'h003e001);//bclr
    c(32'h48419133,26'h003e001);//bclr
    c(32'h498c9a33,26'h003e001);//bclr
    c(32'h48571d33,26'h003e001);//bclr
    c(32'h48c71533,26'h003e001);//bclr
    c(32'h48539db3,26'h003e001);//bclr
    c(32'h69e19e33,26'h0040001);//binv
    c(32'h698218b3,26'h0040001);//binv
    c(32'h68271333,26'h0040001);//binv
    c(32'h69859ab3,26'h0040001);//binv
    c(32'h68a811b3,26'h0040001);//binv
    c(32'h689a96b3,26'h0040001);//binv
    c(32'h69751433,26'h0040001);//binv
    c(32'h69951f33,26'h0040001);//binv
    c(32'h68c110b3,26'h0040001);//binv
    c(32'h68d71db3,26'h0040001);//binv
    c(32'h69d49b33,26'h0040001);//binv
    c(32'h68cf10b3,26'h0040001);//binv
    c(32'h49ce5733,26'h0042001);//bext
    c(32'h49d35233,26'h0042001);//bext
    c(32'h495d5b33,26'h0042001);//bext
    c(32'h494752b3,26'h0042001);//bext
    c(32'h4959d533,26'h0042001);//bext
    c(32'h4960d633,26'h0042001);//bext
    c(32'h48f95eb3,26'h0042001);//bext
    c(32'h48a2d633,26'h0042001);//bext
    c(32'h4971d133,26'h0042001);//bext
    c(32'h484752b3,26'h0042001);//bext
    c(32'h498652b3,26'h0042001);//bext
    c(32'h48ead3b3,26'h0042001);//bext
    c(32'h6173da13,26'h002a401);//rori
    c(32'h61d45a93,26'h002a401);//rori
    c(32'h6069d493,26'h002a401);//rori
    c(32'h60bfda13,26'h002a401);//rori
    c(32'h60b8dd93,26'h002a401);//rori
    c(32'h613cdc93,26'h002a401);//rori
    c(32'h61ecd593,26'h002a401);//rori
    c(32'h6002d393,26'h002a401);//rori
    c(32'h61b5d993,26'h002a401);//rori
    c(32'h618f5413,26'h002a401);//rori
    c(32'h610b5993,26'h002a401);//rori
    c(32'h6096db13,26'h002a401);//rori
    c(32'h28ea1d13,26'h003c401);//bseti
    c(32'h28939413,26'h003c401);//bseti
    c(32'h29a09b13,26'h003c401);//bseti
    c(32'h29d51213,26'h003c401);//bseti
    c(32'h28129893,26'h003c401);//bseti
    c(32'h28799493,26'h003c401);//bseti
    c(32'h287f1713,26'h003c401);//bseti
    c(32'h29f79f93,26'h003c401);//bseti
    c(32'h29d01e93,26'h003c401);//bseti
    c(32'h285f9b93,26'h003c401);//bseti
    c(32'h284d1713,26'h003c401);//bseti
    c(32'h29111b13,26'h003c401);//bseti
    c(32'h49639093,26'h003e401);//bclri
    c(32'h495f1613,26'h003e401);//bclri
    c(32'h48071413,26'h003e401);//bclri
    c(32'h48099713,26'h003e401);//bclri
    c(32'h48171e13,26'h003e401);//bclri
    c(32'h499e1393,26'h003e401);//bclri
    c(32'h48491d93,26'h003e401);//bclri
    c(32'h48371a93,26'h003e401);//bclri
    c(32'h49d39b13,26'h003e401);//bclri
    c(32'h48e61693,26'h003e401);//bclri
    c(32'h492e1593,26'h003e401);//bclri
    c(32'h48381813,26'h003e401);//bclri
    c(32'h69001313,26'h0040401);//binvi
    c(32'h68eb9f93,26'h0040401);//binvi
    c(32'h69911b13,26'h0040401);//binvi
    c(32'h69b21e13,26'h0040401);//binvi
    c(32'h69d11d13,26'h0040401);//binvi
    c(32'h69359a13,26'h0040401);//binvi
    c(32'h68129f13,26'h0040401);//binvi
    c(32'h69f99a13,26'h0040401);//binvi
    c(32'h681b1f13,26'h0040401);//binvi
    c(32'h68e01e93,26'h0040401);//binvi
    c(32'h68421a93,26'h0040401);//binvi
    c(32'h69079713,26'h0040401);//binvi
    c(32'h49d8dc93,26'h0042401);//bexti
    c(32'h4861d113,26'h0042401);//bexti
    c(32'h495ad493,26'h0042401);//bexti
    c(32'h49425793,26'h0042401);//bexti
    c(32'h4990de13,26'h0042401);//bexti
    c(32'h49a7db13,26'h0042401);//bexti
    c(32'h4885d813,26'h0042401);//bexti
    c(32'h48f25d13,26'h0042401);//bexti
    c(32'h4958dd93,26'h0042401);//bexti
    c(32'h48ed5a13,26'h0042401);//bexti
    c(32'h4910d913,26'h0042401);//bexti
    c(32'h48a75193,26'h0042401);//bexti
    c(32'h600e9113,26'h0044001);//clz
    c(32'h60051493,26'h0044001);//clz
    c(32'h60091613,26'h0044001);//clz
    c(32'h600b9e13,26'h0044001);//clz
    c(32'h600c1d13,26'h0044001);//clz
    c(32'h60099a13,26'h0044001);//clz
    c(32'h60021c93,26'h0044001);//clz
    c(32'h60039813,26'h0044001);//clz
    c(32'h600b9893,26'h0044001);//clz
    c(32'h60049a13,26'h0044001);//clz
    c(32'h60089e13,26'h0044001);//clz
    c(32'h60099893,26'h0044001);//clz
    c(32'h601d9293,26'h0046001);//ctz
    c(32'h60191513,26'h0046001);//ctz
    c(32'h60151493,26'h0046001);//ctz
    c(32'h601d9b13,26'h0046001);//ctz
    c(32'h601b1693,26'h0046001);//ctz
    c(32'h60141113,26'h0046001);//ctz
    c(32'h60189113,26'h0046001);//ctz
    c(32'h60151693,26'h0046001);//ctz
    c(32'h601e1e93,26'h0046001);//ctz
    c(32'h60159c93,26'h0046001);//ctz
    c(32'h60179513,26'h0046001);//ctz
    c(32'h60131a93,26'h0046001);//ctz
    c(32'h60201093,26'h0048001);//cpop
    c(32'h60289893,26'h0048001);//cpop
    c(32'h602f9913,26'h0048001);//cpop
    c(32'h60221293,26'h0048001);//cpop
    c(32'h60289393,26'h0048001);//cpop
    c(32'h602a1513,26'h0048001);//cpop
    c(32'h60229913,26'h0048001);//cpop
    c(32'h60251013,26'h0048001);//cpop
    c(32'h60281413,26'h0048001);//cpop
    c(32'h602f1093,26'h0048001);//cpop
    c(32'h602a9393,26'h0048001);//cpop
    c(32'h602f1a93,26'h0048001);//cpop
    c(32'h60491b93,26'h002c001);//sext.b
    c(32'h604b9a93,26'h002c001);//sext.b
    c(32'h60441713,26'h002c001);//sext.b
    c(32'h604b1613,26'h002c001);//sext.b
    c(32'h60409d93,26'h002c001);//sext.b
    c(32'h60431693,26'h002c001);//sext.b
    c(32'h60471e13,26'h002c001);//sext.b
    c(32'h60421b13,26'h002c001);//sext.b
    c(32'h604a1493,26'h002c001);//sext.b
    c(32'h604a1293,26'h002c001);//sext.b
    c(32'h604c1013,26'h002c001);//sext.b
    c(32'h60401c13,26'h002c001);//sext.b
    c(32'h60501c13,26'h002e001);//sext.h
    c(32'h605d9593,26'h002e001);//sext.h
    c(32'h60579f13,26'h002e001);//sext.h
    c(32'h60521193,26'h002e001);//sext.h
    c(32'h60551813,26'h002e001);//sext.h
    c(32'h605f9d93,26'h002e001);//sext.h
    c(32'h605b1c93,26'h002e001);//sext.h
    c(32'h60529913,26'h002e001);//sext.h
    c(32'h60501313,26'h002e001);//sext.h
    c(32'h60551513,26'h002e001);//sext.h
    c(32'h60581a13,26'h002e001);//sext.h
    c(32'h60579a13,26'h002e001);//sext.h
    c(32'h0802c7b3,26'h0030001);//zext.h
    c(32'h080440b3,26'h0030001);//zext.h
    c(32'h0804ceb3,26'h0030001);//zext.h
    c(32'h080745b3,26'h0030001);//zext.h
    c(32'h08024eb3,26'h0030001);//zext.h
    c(32'h08014033,26'h0030001);//zext.h
    c(32'h08014633,26'h0030001);//zext.h
    c(32'h0800c433,26'h0030001);//zext.h
    c(32'h080c44b3,26'h0030001);//zext.h
    c(32'h080849b3,26'h0030001);//zext.h
    c(32'h0804c133,26'h0030001);//zext.h
    c(32'h0808cab3,26'h0030001);//zext.h
    c(32'h698ddf13,26'h0032001);//rev8
    c(32'h6986da93,26'h0032001);//rev8
    c(32'h698fdf13,26'h0032001);//rev8
    c(32'h698f5493,26'h0032001);//rev8
    c(32'h6984da93,26'h0032001);//rev8
    c(32'h69805913,26'h0032001);//rev8
    c(32'h698cd913,26'h0032001);//rev8
    c(32'h6987dd13,26'h0032001);//rev8
    c(32'h698ed093,26'h0032001);//rev8
    c(32'h6981d313,26'h0032001);//rev8
    c(32'h6982d013,26'h0032001);//rev8
    c(32'h69855b93,26'h0032001);//rev8
    c(32'h2873db13,26'h0034001);//orc.b
    c(32'h2870df93,26'h0034001);//orc.b
    c(32'h28725613,26'h0034001);//orc.b
    c(32'h2870d313,26'h0034001);//orc.b
    c(32'h2870d213,26'h0034001);//orc.b
    c(32'h2870de13,26'h0034001);//orc.b
    c(32'h2871da13,26'h0034001);//orc.b
    c(32'h287cd513,26'h0034001);//orc.b
    c(32'h28725213,26'h0034001);//orc.b
    c(32'h28735113,26'h0034001);//orc.b
    c(32'h287bdc93,26'h0034001);//orc.b
    c(32'h287ddf13,26'h0034001);//orc.b
    c(32'h60331b13,26'h1c00004);//illegal_clz_rs2
    c(32'h60831b13,26'h1c00004);//illegal_clz_rs2
    c(32'h61f31b13,26'h1c00004);//illegal_clz_rs2
    c(32'h60969513,26'h1c00004);//illegal_ctz_rs2
    c(32'h61e69513,26'h1c00004);//illegal_ctz_rs2
    c(32'h60301f93,26'h1c00004);//illegal_cpop_rs2
    c(32'h60a01f93,26'h1c00004);//illegal_cpop_rs2
    c(32'h61d01f93,26'h1c00004);//illegal_cpop_rs2
    c(32'h60761413,26'h1c00004);//illegal_sext.b_rs2
    c(32'h60c61413,26'h1c00004);//illegal_sext.b_rs2
    c(32'h61b61413,26'h1c00004);//illegal_sext.b_rs2
    c(32'h60641693,26'h1c00004);//illegal_sext.h_rs2
    c(32'h60d41693,26'h1c00004);//illegal_sext.h_rs2
    c(32'h61a41693,26'h1c00004);//illegal_sext.h_rs2
    c(32'h081a44b3,26'h1c00004);//illegal_zext.h_rs2
    c(32'h083a44b3,26'h1c00004);//illegal_zext.h_rs2
    c(32'h088a44b3,26'h1c00004);//illegal_zext.h_rs2
    c(32'h09fa44b3,26'h1c00004);//illegal_zext.h_rs2
    c(32'h699ed993,26'h1c00004);//illegal_rev8_rs2
    c(32'h69bed993,26'h1c00004);//illegal_rev8_rs2
    c(32'h690ed993,26'h1c00004);//illegal_rev8_rs2
    c(32'h687ed993,26'h1c00004);//illegal_rev8_rs2
    c(32'h2869d713,26'h1c00004);//illegal_orc.b_rs2
    c(32'h2849d713,26'h1c00004);//illegal_orc.b_rs2
    c(32'h28f9d713,26'h1c00004);//illegal_orc.b_rs2
    c(32'h2989d713,26'h1c00004);//illegal_orc.b_rs2
    c(32'h638b5193,26'h1c00004);//illegal_rori_shamt5
    c(32'h2b579613,26'h1c00004);//illegal_bseti_shamt5
    c(32'h4bdd1a93,26'h1c00004);//illegal_bclri_shamt5
    c(32'h6baa9e13,26'h1c00004);//illegal_binvi_shamt5
    c(32'h4b8fd013,26'h1c00004);//illegal_bexti_shamt5
    c(32'h207302b3,26'h1c00004);//illegal_zba_f3_0
    c(32'h207312b3,26'h1c00004);//illegal_zba_f3_1
    c(32'h207332b3,26'h1c00004);//illegal_zba_f3_3
    c(32'h207352b3,26'h1c00004);//illegal_zba_f3_5
    c(32'h207372b3,26'h1c00004);//illegal_zba_f3_7
    c(32'h207312b3,26'h1c00004);//illegal_op_f7_10_f3_1
    c(32'h627312b3,26'h1c00004);//illegal_op_f7_31_f3_1
    c(32'h2c7312b3,26'h1c00004);//illegal_op_f7_16_f3_1
    c(32'h4a7312b3,26'h1c00004);//illegal_op_f7_25_f3_1
    c(32'h787312b3,26'h1c00004);//illegal_op_f7_3c_f3_1

    for (n = 0; n < 200000; n = n + 1) begin
        w = $random;
        if (n[0]) begin
            case ($random & 15)
                0: opc = 7'h33;  1: opc = 7'h13;  2: opc = 7'h03;  3: opc = 7'h23;
                4: opc = 7'h63;  5: opc = 7'h6F;  6: opc = 7'h67;  7: opc = 7'h37;
                8: opc = 7'h17;  9: opc = 7'h73;  10: opc = 7'h2F; 11: opc = 7'h0F;
                12: opc = 7'h0B; 13: opc = 7'h33; 14: opc = 7'h13; default: opc = 7'h2F;
            endcase
            w[6:0] = opc;
            if (n[1]) w[31:25] = {$random} % 8 == 0 ? w[31:25] : (7'h01 << ({$random} % 7)) & 7'h7F & $random | (n[2] ? 7'h00 : 7'h20);
            if (n[3] && opc == 7'h73 && w[14:12] == 3'd0) w[19:7] = 13'd0;
        end
        eq(w);
    end
    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

initial begin
    $dumpfile("testbench.vcd");
    $dumpvars(0, testbench);
end

endmodule
