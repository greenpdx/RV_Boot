// verilator lint_off UNUSED
// RVP_DECODE
// ID of the pipeline core: RV_DECODE, the register read with write-through
// from WB, the redirect from ID, and the ID/EX register.
//
// Register read  RV_REGFILE (in RVP_CORE) reads o_Rs1 and o_Rs2. Its flops
// are written at the clock edge at the end of WB, so in the clock an
// instruction is in WB a read of its rd still gives the old value. The
// write-through takes the value being written (RV_REGFILE o_Write_Data)
// in that case.
//
// Registers read  from the opcode, so a stray rs field inside an
// immediate never looks like a use:
//   rs1  everything but LUI, AUIPC and JAL
//   rs2  register ops, branches, stores and atomics
// o_EX_Rs1 and o_EX_Rs2 are 0 for a register not read, and x0 never
// forwards, so RVP_HAZARD needs no use bits.
//
// Redirect from ID (o_Jump_ID)  JAL, and with P_PREDICT a backward branch
// (negative immediate), predicted taken. The target is the PC in ID plus
// o_Imm, on the PC adder. The branch takes its prediction to EX
// (o_EX_Pred), where RVP_EXEC checks it.
//
// ID/EX register  a bubble on i_Kill_EX (a redirect from EX or a restart
// from MEM: this instruction is on the wrong path) and on i_Stall_ID
// (this instruction waits in ID: load-use). i_Hold_EX (the data port
// freeze) keeps it, but takes rs1 and rs2 again from the forward muxes
// in EX (i_EX_Rs1_Fwd, i_EX_Rs2_Fwd): WB gets a bubble while EX holds,
// so a value forwarded from WB would be gone the next clock. It is also
// high while a MUL or crc works in EX; a restart from MEM then still
// kills it (i_Kill_EX under i_Hold_EX).
//
// o_Rs1_Read, o_Rs2_Read  the registers the ID instruction reads (0 if
// none), for the load-use check.

module RVP_DECODE #(
    parameter P_PREDICT = 1
) (
    input             i_Clk,
    input             i_Rst,
    /* IF2/ID register */
    input             i_Valid,
    input  [31:0]     i_PC,
    input  [31:0]     i_PC_Plus_4,
    input  [31:0]     i_Instr,
    /* from RVP_HAZARD */
    input             i_Stall_ID,
    input             i_Kill_EX,
    input             i_Hold_EX,
    input  [31:0]     i_EX_Rs1_Fwd,
    input  [31:0]     i_EX_Rs2_Fwd,
    /* register file */
    output [4:0]      o_Rs1,
    output [4:0]      o_Rs2,
    output [4:0]      o_Rs1_Read,
    output [4:0]      o_Rs2_Read,
    input  [31:0]     i_Rs1_Data,
    input  [31:0]     i_Rs2_Data,
    /* write-through from WB */
    input             i_WB_We,
    input  [4:0]      i_WB_Rd,
    input  [31:0]     i_WB_Data,
    /* redirect from ID */
    output            o_Jump_ID,
    output [31:0]     o_Imm,
    /* ID/EX register */
    output reg        o_EX_Valid,
    output reg [31:0] o_EX_PC,
    output reg [31:0] o_EX_PC_Plus_4,
    output reg [31:0] o_EX_Instr,
    output reg [4:0]  o_EX_Rd,
    output reg        o_EX_We,
    output reg [4:0]  o_EX_Rs1,
    output reg [4:0]  o_EX_Rs2,
    output reg [31:0] o_EX_Rs1_Data,
    output reg [31:0] o_EX_Rs2_Data,
    output reg [31:0] o_EX_Imm,
    output reg [5:0]  o_EX_ALU_Op,
    output reg [1:0]  o_EX_A_Sel,
    output reg        o_EX_B_Sel,
    output reg [2:0]  o_EX_Funct3,
    output reg [3:0]  o_EX_Unit,
    output reg [2:0]  o_EX_Sub_Op,
    output reg        o_EX_Illegal,
    output reg        o_EX_Pred
);
    // RV_CODES BEGIN UNIT SUB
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
    // RV_CODES END

    wire [4:0]  w_Rd, w_Rs1, w_Rs2;
    wire [2:0]  w_Funct3, w_Sub_Op;
    wire [3:0]  w_Unit, w_WB_Sel;
    wire [5:0]  w_ALU_Op;
    wire [1:0]  w_A_Sel, w_CSR_Op;
    wire        w_B_Sel, w_Reg_Write, w_Illegal, w_CSR_Imm, w_CSR_Src_Zero;
    wire [31:0] w_Imm, w_Zimm;
    wire [11:0] w_CSR_Addr;

    RV_DECODE u_dec (
        .i_Instruction(i_Instr),
        .o_Rd(w_Rd), .o_Rs1(w_Rs1), .o_Rs2(w_Rs2), .o_Funct3(w_Funct3),
        .o_Unit(w_Unit), .o_Sub_Op(w_Sub_Op), .o_Reg_Write(w_Reg_Write), .o_Illegal(w_Illegal),
        .o_ALU_Op(w_ALU_Op), .o_ALU_A_Sel(w_A_Sel), .o_ALU_B_Sel(w_B_Sel),
        .o_WB_Sel(w_WB_Sel), .o_CSR_Imm(w_CSR_Imm), .o_Immediate(w_Imm), .o_Zimm(w_Zimm),
        .o_CSR_Addr(w_CSR_Addr), .o_CSR_Op(w_CSR_Op), .o_CSR_Src_Zero(w_CSR_Src_Zero)
    );

    /* which registers the instruction reads, from the opcode */
    wire [6:0] w_Op = i_Instr[6:0];
    wire w_Rs1_Used = !(w_Op == 7'b0110111 || w_Op == 7'b0010111 || w_Op == 7'b1101111);
    wire w_Rs2_Used =  (w_Op == 7'b0110011 || w_Op == 7'b1100011 || w_Op == 7'b0100011 ||
                        w_Op == 7'b0101111 || w_Op == 7'b0001011);   /* AMO, crc */
    wire [4:0] w_Rs1_Read = w_Rs1_Used ? w_Rs1 : 5'd0;
    wire [4:0] w_Rs2_Read = w_Rs2_Used ? w_Rs2 : 5'd0;

    assign o_Rs1 = w_Rs1;
    assign o_Rs2 = w_Rs2;
    assign o_Rs1_Read = i_Valid ? w_Rs1_Read : 5'd0;
    assign o_Rs2_Read = i_Valid ? w_Rs2_Read : 5'd0;

    /* write-through */
    wire [31:0] w_Rs1_Val = (i_WB_We && i_WB_Rd == w_Rs1_Read && w_Rs1_Read != 5'd0) ? i_WB_Data : i_Rs1_Data;
    wire [31:0] w_Rs2_Val = (i_WB_We && i_WB_Rd == w_Rs2_Read && w_Rs2_Read != 5'd0) ? i_WB_Data : i_Rs2_Data;

    /* redirect from ID */
    wire w_JAL  = (w_Unit == U_JUMP) && (w_Sub_Op == S_JAL);
    wire w_Pred = (P_PREDICT != 0) && (w_Unit == U_BRANCH) && w_Imm[31];
    assign o_Jump_ID = i_Valid && !w_Illegal && (w_JAL || w_Pred);
    assign o_Imm     = w_Imm;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            o_EX_Valid <= 1'b0;
            o_EX_PC <= 32'b0; o_EX_PC_Plus_4 <= 32'b0; o_EX_Instr <= 32'h0000_0013;
            o_EX_Rd <= 5'b0; o_EX_We <= 1'b0; o_EX_Rs1 <= 5'b0; o_EX_Rs2 <= 5'b0;
            o_EX_Rs1_Data <= 32'b0; o_EX_Rs2_Data <= 32'b0; o_EX_Imm <= 32'b0;
            o_EX_ALU_Op <= 6'b0; o_EX_A_Sel <= 2'b0; o_EX_B_Sel <= 1'b0; o_EX_Funct3 <= 3'b0;
            o_EX_Unit <= 4'b0; o_EX_Sub_Op <= 3'b0; o_EX_Illegal <= 1'b0; o_EX_Pred <= 1'b0;
        end
        else begin
            if (i_Hold_EX) begin
                if (i_Kill_EX)
                    o_EX_Valid <= 1'b0;
                o_EX_Rs1_Data <= i_EX_Rs1_Fwd;
                o_EX_Rs2_Data <= i_EX_Rs2_Fwd;
            end
            else begin
                o_EX_Valid <= i_Valid && !i_Kill_EX && !i_Stall_ID;
                if (!i_Stall_ID) begin
                    o_EX_PC        <= i_PC;
                    o_EX_PC_Plus_4 <= i_PC_Plus_4;
                    o_EX_Instr     <= i_Instr;
                    o_EX_Rd        <= w_Rd;
                    o_EX_We        <= w_Reg_Write && (w_Rd != 5'd0);
                    o_EX_Rs1       <= w_Rs1_Read;
                    o_EX_Rs2       <= w_Rs2_Read;
                    o_EX_Rs1_Data  <= w_Rs1_Val;
                    o_EX_Rs2_Data  <= w_Rs2_Val;
                    o_EX_Imm       <= w_Imm;
                    o_EX_ALU_Op    <= w_ALU_Op;
                    o_EX_A_Sel     <= w_A_Sel;
                    o_EX_B_Sel     <= w_B_Sel;
                    o_EX_Funct3    <= w_Funct3;
                    o_EX_Unit      <= w_Unit;
                    o_EX_Sub_Op    <= w_Sub_Op;
                    o_EX_Illegal   <= w_Illegal;
                    o_EX_Pred      <= w_Pred;
                end
            end
        end
    end
endmodule
