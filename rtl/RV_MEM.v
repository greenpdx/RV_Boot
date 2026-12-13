// RV_MEM
// Memory stage (was RV_MEM_ADDR_MUX, RV_LSU and RV_ATOMIC), plus the
// address register that keeps the ALU off the bus.
//
// Address register
//   i_Addr_Load (EXEC of a load, store, LR, SC or AMO) keeps the address,
//   the ALU result, or rs1 when i_Addr_Rs1 is high (an AMO, whose ALU is
//   busy with the AMO op). Every data access then starts from this
//   register, so the path regfile, ALU, bus decode, trap is cut in two
//   and costs no extra clock.
//
//   i_Addr_Sel  o_Mem_Addr          used in
//   0           PC                  fetch
//   1           address register    load, store, LR, SC, AMO
//   3           PC + 4              prefetch in the last step, so the next
//                                   fetch takes one clock
//   2           PC                  free
//
// Store
//   o_Byte_Enable  sb 0001, 0010, 0100 or 1000 by address
//                  sh 0011 or 1100,  sw 1111,  0000 when not storing
//   o_Mem_Write_Data copies the byte or halfword into every lane. The
//                  data is rs2, or the ALU result in the AMO write step
//                  (i_Store_AMO).
// Load
//   Picks the byte or halfword from i_Mem_Read_Data by address, sign
//   extends (lb, lh) or zero extends (lbu, lhu), and keeps it on
//   i_Load_Latch for the write back step and the AMO step.
// Misaligned
//   lh, lhu, sh need address bit 0 clear, lw, sw and the atomics bits 1
//   and 0. o_Misaligned_Load and o_Misaligned_Store go to RV_TRAP.
//   funct3 000 b, 001 h, 010 w, 100 bu, 101 hu. Others never write, are
//   never misaligned and load zero, the decoder already traps them.
//
// Reservation for LR.W and SC.W, one hart
//   i_LR_Set    end of LR.W, keep the word address and mark it valid
//   i_SC_Done   end of SC.W, the reservation ends, stored or not
//   i_Res_Clear trap entry, MRET or debug halt, the reservation ends
//   o_SC_Ok     the reservation is valid and covers the address register
//   o_SC_Result value for rd of SC.W, 0 when it stores, 1 when it fails
//   A new LR.W replaces the old one. Stores by this hart and by the DMA
//   do not end it.

module RV_MEM (
    input         i_Clk,
    input         i_Rst,
    input  [31:0] i_PC,
    input  [31:0] i_PC_Plus_4,
    input  [31:0] i_ALU_Result,
    input  [31:0] i_Rs1_Data,
    input  [31:0] i_Rs2_Data,
    input  [2:0]  i_Funct3,
    input  [1:0]  i_Addr_Sel,
    input         i_Addr_Load,
    input         i_Addr_Rs1,
    input         i_Access_R,
    input         i_Access_W,
    input         i_Load_Latch,
    input         i_Store_AMO,
    input  [31:0] i_Mem_Read_Data,
    input         i_LR_Set,
    input         i_SC_Done,
    input         i_Res_Clear,
    output reg [31:0] o_Mem_Addr,
    output [31:0] o_Mem_Write_Data,
    output [3:0]  o_Byte_Enable,
    output [31:0] o_Load_Data,
    output        o_Misaligned_Load,
    output        o_Misaligned_Store,
    output        o_SC_Ok,
    output [31:0] o_SC_Result
);
    // RV_CODES BEGIN ADDR
    /* Memory address */
    localparam [1:0] ADDR_PC  = 2'd0;   // fetch
    localparam [1:0] ADDR_REG = 2'd1;   // the address register, loads stores and atomics
    localparam [1:0] ADDR_PCN = 2'd3;   // PC + 4, the prefetch
    // RV_CODES END
    localparam [1:0] c_SIZE_B = 2'b00;
    localparam [1:0] c_SIZE_H = 2'b01;
    localparam [1:0] c_SIZE_W = 2'b10;

    reg [31:0] r_Addr;
    reg [31:0] r_MDR;
    reg        r_Res_Valid;
    reg [29:0] r_Res_Addr;

    /* ---------- address ---------- */
    always @(*) begin
        case (i_Addr_Sel)
            ADDR_REG: o_Mem_Addr = r_Addr;
            ADDR_PCN: o_Mem_Addr = i_PC_Plus_4;
            default:  o_Mem_Addr = i_PC;
        endcase
    end

    wire [1:0] w_Size     = i_Funct3[1:0];
    wire [1:0] w_Off      = r_Addr[1:0];
    wire       w_Valid    = (i_Funct3 == 3'b000) | (i_Funct3 == 3'b001) | (i_Funct3 == 3'b010) |
                            (i_Funct3 == 3'b100) | (i_Funct3 == 3'b101);
    wire       w_Misaligned = w_Valid & (((w_Size == c_SIZE_H) &  w_Off[0]) |
                                         ((w_Size == c_SIZE_W) & (w_Off != 2'b00)));
    assign o_Misaligned_Load  = i_Access_R & w_Misaligned;
    assign o_Misaligned_Store = i_Access_W & w_Misaligned;

    /* ---------- store ---------- */
    wire [31:0] w_Store = i_Store_AMO ? i_ALU_Result : i_Rs2_Data;
    reg [3:0]  t_BE;
    reg [31:0] t_WData;
    always @(*) begin
        case (w_Size)
            c_SIZE_B: begin
                t_BE    = 4'b0001 << w_Off;
                t_WData = {4{w_Store[7:0]}};
            end
            c_SIZE_H: begin
                t_BE    = w_Off[1] ? 4'b1100 : 4'b0011;
                t_WData = {2{w_Store[15:0]}};
            end
            c_SIZE_W: begin
                t_BE    = 4'b1111;
                t_WData = w_Store;
            end
            default: begin
                t_BE    = 4'b0000;
                t_WData = 32'b0;
            end
        endcase
    end
    assign o_Byte_Enable    = (i_Access_W & w_Valid & ~w_Misaligned) ? t_BE : 4'b0000;
    assign o_Mem_Write_Data = t_WData;

    /* ---------- load ---------- */
    reg  [7:0]  t_Byte;
    wire [15:0] w_Half = w_Off[1] ? i_Mem_Read_Data[31:16] : i_Mem_Read_Data[15:0];
    always @(*) begin
        case (w_Off)
            2'd0:    t_Byte = i_Mem_Read_Data[7:0];
            2'd1:    t_Byte = i_Mem_Read_Data[15:8];
            2'd2:    t_Byte = i_Mem_Read_Data[23:16];
            default: t_Byte = i_Mem_Read_Data[31:24];
        endcase
    end
    reg [31:0] t_Load_Ext;
    always @(*) begin
        case (i_Funct3)
            3'b000:  t_Load_Ext = {{24{t_Byte[7]}}, t_Byte};
            3'b001:  t_Load_Ext = {{16{w_Half[15]}}, w_Half};
            3'b010:  t_Load_Ext = i_Mem_Read_Data;
            3'b100:  t_Load_Ext = {24'b0, t_Byte};
            3'b101:  t_Load_Ext = {16'b0, w_Half};
            default: t_Load_Ext = 32'b0;
        endcase
    end
    assign o_Load_Data = r_MDR;

    /* ---------- reservation ---------- */
    assign o_SC_Ok     = r_Res_Valid && (r_Res_Addr == r_Addr[31:2]);
    assign o_SC_Result = {31'b0, ~o_SC_Ok};

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Addr      <= 32'b0;
            r_MDR       <= 32'b0;
            r_Res_Valid <= 1'b0;
            r_Res_Addr  <= 30'b0;
        end
        else begin
            if (i_Addr_Load)
                r_Addr <= i_Addr_Rs1 ? i_Rs1_Data : i_ALU_Result;
            if (i_Load_Latch)
                r_MDR <= t_Load_Ext;
            if (i_Res_Clear || i_SC_Done)
                r_Res_Valid <= 1'b0;
            else if (i_LR_Set) begin
                r_Res_Valid <= 1'b1;
                r_Res_Addr  <= r_Addr[31:2];
            end
        end
    end
endmodule
