// verilator lint_off UNUSED
// RVP_EXEC
// EX of the pipeline core: the forward muxes, RV_EXEC (the ALU and the
// branch compare, unchanged from the FSM core), the branch check and
// JALR, and the EX/MEM register.
//
// Forward muxes  rs1 and rs2 from the ID/EX register, or the rd value of
// the instruction in MEM or in WB (code FWD, picked by RVP_HAZARD).
// o_Rs1_Fwd is also the JALR base on the PC adder.
//
// rd value  from EX on an instruction carries one value for rd:
//   JAL, JALR   PC + 4, kept since IF1
//   the rest    the RV_EXEC result (ALU ops, LUI, AUIPC)
//
// Late rd value  o_Load is high for a load, LR, SC, AMO or a CSR
// instruction: its rd value is only known in MEM (the MDR, the SC result,
// the old CSR value), so RVP_HAZARD
// holds back an instruction in ID that reads it (load-use stall).
//
// Loads and stores  the address is the ALU result (rs1 + immediate);
// o_Mem_Go tells RVP_MEM to take it into the address register as the
// instruction moves to MEM. Store data is rs2 after forwarding, kept in
// EX/MEM. LR and SC go as a load and a store (o_MEM_Load, o_MEM_Store,
// their ALU result is rs1 + 0); an AMO (o_MEM_Amo) takes rs1 itself as
// the address, as RV_MEM i_Addr_Rs1 on RV_CORE, because its ALU op is the
// AMO op, which RVP_MEM does on the old value (o_MEM_ALU_Op).
//
// MUL and crc (step 4)  RV_IMUL and RV_XICRC, the units of RV_CORE, work
// in EX. The first EX clock of the instruction starts the unit with rs1
// and rs2 after forwarding (r_Started then marks it started). EX then
// holds it until the unit's o_Done (o_EX_Busy: RVP_HAZARD stalls IF1 to
// ID and holds ID/EX, EX/MEM gets bubbles), and the result goes into
// EX/MEM as the rd value, which forwards like an ALU value. o_Done of the
// last op is still high in the start clock, so it only counts once
// r_Started is set. A restart from MEM (i_Kill_MEM) throws the
// instruction away; the unit has no side effects and the next start
// begins again.
//
// i_Hold (the data port freeze) keeps EX/MEM; i_Kill_MEM (restart from
// MEM) puts a bubble in it.
//
// Redirect from EX
//   o_Jalr        JALR: target rs1 + immediate, bit 0 cleared
//   o_Mispredict  a branch whose outcome is not what ID predicted;
//                 o_Taken says which way it went (target PC + immediate,
//                 or PC + 4)
//
// For the commit point in MEM (step 3) EX/MEM also carries:
//   o_MEM_Unit, o_MEM_Sub_Op, o_MEM_Illegal   from the decoder
//   o_MEM_Jump_Bad   a jump, or a branch going taken, whose target has
//                    bit 1 set (RV_EXEC o_Target_1, as RV_CORE uses it);
//                    o_MEM_Result then holds the target (RV_EXEC result)
//                    for mtval, as the instruction traps and writes no rd
//   o_MEM_Store_Data the CSR write value for a CSR instruction (rs1 after
//                    forwarding, or zimm), else rs2 for a store
// A misaligned jump or branch still redirects from EX or ID; the trap in
// MEM throws away what was fetched there.

module RVP_EXEC (
    input             i_Clk,
    input             i_Rst,
    /* ID/EX register */
    input             i_Valid,
    input  [31:0]     i_PC,
    input  [31:0]     i_PC_Plus_4,
    input  [31:0]     i_Instr,
    input  [4:0]      i_Rd,
    input             i_We,
    input  [31:0]     i_Rs1_Data,
    input  [31:0]     i_Rs2_Data,
    input  [31:0]     i_Imm,
    input  [5:0]      i_ALU_Op,
    input  [1:0]      i_A_Sel,
    input             i_B_Sel,
    input  [2:0]      i_Funct3,
    input  [3:0]      i_Unit,
    input  [2:0]      i_Sub_Op,
    input             i_Illegal,
    input             i_Pred,
    /* forwarding */
    input  [1:0]      i_Fwd_Rs1,
    input  [1:0]      i_Fwd_Rs2,
    input  [31:0]     i_MEM_Data,
    input  [31:0]     i_WB_Data,
    input             i_Hold,
    input             i_Kill_MEM,
    /* redirect from EX */
    output [31:0]     o_Rs1_Fwd,
    output [31:0]     o_Rs2_Fwd,
    output [31:0]     o_Addr,
    output            o_Mem_Go,
    output            o_Load,
    output            o_Jalr,
    output            o_Mispredict,
    output            o_Taken,
    output            o_EX_Busy,
    /* EX/MEM register */
    output reg        o_MEM_Valid,
    output reg [31:0] o_MEM_PC,
    output reg [31:0] o_MEM_Instr,
    output reg [4:0]  o_MEM_Rd,
    output reg        o_MEM_We,
    output reg [31:0] o_MEM_Result,
    output reg [31:0] o_MEM_PC_Plus_4,
    output reg [2:0]  o_MEM_Funct3,
    output reg        o_MEM_Load,
    output reg        o_MEM_Store,
    output reg        o_MEM_Amo,
    output reg [5:0]  o_MEM_ALU_Op,
    output reg [31:0] o_MEM_Store_Data,
    output reg [3:0]  o_MEM_Unit,
    output reg [2:0]  o_MEM_Sub_Op,
    output reg        o_MEM_Illegal,
    output reg        o_MEM_Jump_Bad
);
    // RV_CODES BEGIN UNIT SUB FWD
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
    /* Forward select for rs1 and rs2 in EX */
    localparam [1:0] FW_REG = 2'd0;   // the value read in ID (with write-through from WB)
    localparam [1:0] FW_MEM = 2'd1;   // rd value in EX/MEM
    localparam [1:0] FW_WB  = 2'd2;   // rd value in MEM/WB
    // RV_CODES END

    reg [31:0] t_Rs1, t_Rs2;
    always @(*) begin
        case (i_Fwd_Rs1)
            FW_MEM:  t_Rs1 = i_MEM_Data;
            FW_WB:   t_Rs1 = i_WB_Data;
            default: t_Rs1 = i_Rs1_Data;
        endcase
        case (i_Fwd_Rs2)
            FW_MEM:  t_Rs2 = i_MEM_Data;
            FW_WB:   t_Rs2 = i_WB_Data;
            default: t_Rs2 = i_Rs2_Data;
        endcase
    end
    assign o_Rs1_Fwd = t_Rs1;
    assign o_Rs2_Fwd = t_Rs2;

    wire [31:0] w_ALU_Result, w_CSR_Wdata;
    wire        w_Target_1, w_Branch_Taken;
    RV_EXEC u_exec (
        .i_Rs1_Data(t_Rs1), .i_Rs2_Data(t_Rs2), .i_PC(i_PC), .i_Load_Data(32'b0),
        .i_Immediate(i_Imm), .i_Zimm({27'b0, i_Instr[19:15]}), .i_A_Sel(i_A_Sel), .i_B_Sel(i_B_Sel),
        .i_ALU_Op(i_ALU_Op), .i_Funct3(i_Funct3), .i_CSR_Imm(i_Funct3[2]),
        .o_Result(w_ALU_Result), .o_Target_1(w_Target_1), .o_Branch_Taken(w_Branch_Taken),
        .o_CSR_Wdata(w_CSR_Wdata)
    );

    wire w_Jump   = (i_Unit == U_JUMP);
    wire w_Branch = (i_Unit == U_BRANCH);
    assign o_Jalr       = i_Valid && w_Jump && (i_Sub_Op == S_JALR);
    assign o_Taken      = w_Branch_Taken;
    assign o_Mispredict = i_Valid && w_Branch && (w_Branch_Taken != i_Pred);

    wire w_CSR      = (i_Unit == U_CSR);
    wire w_Jump_Bad = (w_Jump || (w_Branch && w_Branch_Taken)) && w_Target_1;
    wire [31:0] w_Result = (w_Jump && !w_Jump_Bad) ? i_PC_Plus_4 : w_ALU_Result;

    /* MUL and crc: start on the first EX clock, hold EX until done */
    wire w_MUL = (i_Unit == U_MUL);
    wire w_CRC = (i_Unit == U_CRC);
    reg  r_Started;
    wire w_Start = i_Valid && (w_MUL || w_CRC) && !r_Started;
    wire [31:0] w_MUL_Result, w_CRC_Result;
    wire        w_MUL_Done, w_CRC_Done;
    RV_IMUL u_mul (
        .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Start(w_Start && w_MUL),
        .i_A(t_Rs1), .i_B(t_Rs2), .i_Funct3(i_Funct3),
        .o_Result(w_MUL_Result), .o_Done(w_MUL_Done)
    );
    RV_XICRC u_crc (
        .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Start(w_Start && w_CRC),
        .i_A(t_Rs1), .i_B(t_Rs2), .i_Funct3(i_Funct3),
        .o_Result(w_CRC_Result), .o_Done(w_CRC_Done)
    );
    wire w_Unit_Done = r_Started && (w_MUL ? w_MUL_Done : w_CRC_Done);
    assign o_EX_Busy = i_Valid && (w_MUL || w_CRC) && !w_Unit_Done;
    always @(posedge i_Clk or posedge i_Rst)
        if (i_Rst)                                r_Started <= 1'b0;
        else if (i_Kill_MEM || (!i_Hold && !o_EX_Busy)) r_Started <= 1'b0;   /* EX takes the next one */
        else if (w_Start)                         r_Started <= 1'b1;

    wire [31:0] w_EX_Result = w_MUL ? w_MUL_Result : w_CRC ? w_CRC_Result : w_Result;

    wire w_Load  = (i_Instr[6:0] == 7'b0000011);
    wire w_Store = (i_Instr[6:0] == 7'b0100011);
    wire w_LR    = (i_Unit == U_LSU) && (i_Sub_Op == S_LR);
    wire w_SC    = (i_Unit == U_LSU) && (i_Sub_Op == S_SC);
    wire w_AMO   = (i_Unit == U_LSU) && (i_Sub_Op == S_AMO);
    assign o_Load   = i_Valid && (w_Load || w_LR || w_SC || w_AMO || w_CSR);
    assign o_Addr   = w_AMO ? t_Rs1 : w_ALU_Result;
    assign o_Mem_Go = i_Valid && (w_Load || w_Store || w_LR || w_SC || w_AMO) && !i_Hold && !i_Kill_MEM;
    wire   w_Pass   = i_Valid && !i_Kill_MEM && !o_EX_Busy;   /* EX/MEM takes it, not a bubble */

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            o_MEM_Valid  <= 1'b0;
            o_MEM_PC     <= 32'b0;
            o_MEM_Instr  <= 32'h0000_0013;
            o_MEM_Rd     <= 5'b0;
            o_MEM_We     <= 1'b0;
            o_MEM_Result <= 32'b0;
            o_MEM_PC_Plus_4  <= 32'b0;
            o_MEM_Funct3     <= 3'b0;
            o_MEM_Load       <= 1'b0;
            o_MEM_Store      <= 1'b0;
            o_MEM_Amo        <= 1'b0;
            o_MEM_ALU_Op     <= 6'b0;
            o_MEM_Store_Data <= 32'b0;
            o_MEM_Unit       <= U_ALU;
            o_MEM_Sub_Op     <= S_NONE;
            o_MEM_Illegal    <= 1'b0;
            o_MEM_Jump_Bad   <= 1'b0;
        end
        else if (!i_Hold) begin
            o_MEM_Valid  <= w_Pass;
            o_MEM_PC     <= i_PC;
            o_MEM_Instr  <= i_Instr;
            o_MEM_Rd     <= i_Rd;
            o_MEM_We     <= w_Pass && i_We;
            o_MEM_Result <= w_EX_Result;
            o_MEM_PC_Plus_4  <= i_PC_Plus_4;
            o_MEM_Funct3     <= i_Funct3;
            o_MEM_Load       <= w_Pass && (w_Load || w_LR);
            o_MEM_Store      <= w_Pass && (w_Store || w_SC);
            o_MEM_Amo        <= w_Pass && w_AMO;
            o_MEM_ALU_Op     <= i_ALU_Op;
            o_MEM_Store_Data <= w_CSR ? w_CSR_Wdata : t_Rs2;
            o_MEM_Unit       <= i_Unit;
            o_MEM_Sub_Op     <= i_Sub_Op;
            o_MEM_Illegal    <= i_Illegal;
            o_MEM_Jump_Bad   <= w_Jump_Bad;
        end
    end

endmodule
