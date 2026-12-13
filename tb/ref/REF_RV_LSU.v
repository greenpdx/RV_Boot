// REF_RV_LSU, the block as it was before the December 2026 refactor.
// Kept only as the golden model for the equivalence tests in tb/. Not part of the chip.
// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_LSU
// Load and store unit for a 32-bit word memory with byte enables.
//
// Store
//   o_Byte_Enable  sb 0001, 0010, 0100 or 1000 by address
//                  sh 0011 or 1100,  sw 1111,  0000 when not storing
//   o_Mem_Write_Data copies the byte or halfword into every lane, so the
//                  memory only needs the byte enables
//   o_Mem_Write    i_Mem_Write, blocked when the address is misaligned
//
// Load
//   Picks the byte or halfword from i_Mem_Read_Data by address, then
//   sign extends (lb, lh) or zero extends (lbu, lhu). lw passes the word.
//   The result is latched on i_Load_Latch and held on o_Load_Data for
//   the writeback step (and the AMO step later).
//
// Misaligned
//   lh, lhu, sh need address bit 0 clear. lw, sw need bits 1 and 0 clear.
//   o_Misaligned_Load and o_Misaligned_Store go to RV_TRAP_UNIT.
//
// funct3  000 b, 001 h, 010 w, 100 bu, 101 hu. Others never write, are
// never misaligned and load zero. The decoder already traps them.
// Only i_Addr[1:0] is used here, the memory takes i_Addr[31:2] from
// RV_MEM_ADDR_MUX.

module REF_RV_LSU (
    input         i_Clk,
    input         i_Rst,
    input  [31:0] i_Addr,
    input  [2:0]  i_Funct3,
    input  [31:0] i_Store_Data,
    input  [31:0] i_Mem_Read_Data,
    input         i_Mem_Read,
    input         i_Mem_Write,
    input         i_Load_Latch,
    output [31:0] o_Mem_Write_Data,
    output [3:0]  o_Byte_Enable,
    output        o_Mem_Write,
    output [31:0] o_Load_Data,
    output        o_Misaligned_Load,
    output        o_Misaligned_Store
);
    localparam c_SIZE_B = 2'b00;
    localparam c_SIZE_H = 2'b01;
    localparam c_SIZE_W = 2'b10;

    wire [1:0] w_Size     = i_Funct3[1:0];
    wire       w_Unsigned = i_Funct3[2];
    wire [1:0] w_Off      = i_Addr[1:0];

    /* ---------- Valid size, 011 110 111 are not loads or stores ---------- */
    wire w_Valid = (i_Funct3 == 3'b000) | (i_Funct3 == 3'b001) | (i_Funct3 == 3'b010) |
                   (i_Funct3 == 3'b100) | (i_Funct3 == 3'b101);

    /* ---------- Misaligned ---------- */
    wire w_Misaligned = w_Valid & (((w_Size == c_SIZE_H) &  w_Off[0]) |
                                   ((w_Size == c_SIZE_W) & (w_Off != 2'b00)));

    assign o_Misaligned_Load  = i_Mem_Read  & w_Misaligned;
    assign o_Misaligned_Store = i_Mem_Write & w_Misaligned;
    assign o_Mem_Write        = i_Mem_Write & w_Valid & ~w_Misaligned;

    /* ---------- Store ---------- */
    reg [3:0]  r_BE;
    reg [31:0] r_WData;
    always @(*) begin
        case (w_Size)
            c_SIZE_B: begin
                r_BE    = 4'b0001 << w_Off;
                r_WData = {4{i_Store_Data[7:0]}};
            end
            c_SIZE_H: begin
                r_BE    = w_Off[1] ? 4'b1100 : 4'b0011;
                r_WData = {2{i_Store_Data[15:0]}};
            end
            c_SIZE_W: begin
                r_BE    = 4'b1111;
                r_WData = i_Store_Data;
            end
            default: begin
                r_BE    = 4'b0000;
                r_WData = 32'b0;
            end
        endcase
    end

    assign o_Byte_Enable    = o_Mem_Write ? r_BE : 4'b0000;
    assign o_Mem_Write_Data = r_WData;

    /* ---------- Load ---------- */
    reg  [7:0]  r_Byte;
    wire [15:0] w_Half = w_Off[1] ? i_Mem_Read_Data[31:16] : i_Mem_Read_Data[15:0];

    always @(*) begin
        case (w_Off)
            2'd0:    r_Byte = i_Mem_Read_Data[7:0];
            2'd1:    r_Byte = i_Mem_Read_Data[15:8];
            2'd2:    r_Byte = i_Mem_Read_Data[23:16];
            default: r_Byte = i_Mem_Read_Data[31:24];
        endcase
    end

    reg [31:0] r_Load_Ext;
    always @(*) begin
        case (i_Funct3)
            3'b000:  r_Load_Ext = {{24{r_Byte[7]}}, r_Byte};
            3'b001:  r_Load_Ext = {{16{w_Half[15]}}, w_Half};
            3'b010:  r_Load_Ext = i_Mem_Read_Data;
            3'b100:  r_Load_Ext = {24'b0, r_Byte};
            3'b101:  r_Load_Ext = {16'b0, w_Half};
            default: r_Load_Ext = 32'b0;
        endcase
    end

    /* ---------- Load data register ---------- */
    reg [31:0] r_MDR;
    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst)
            r_MDR <= 32'b0;
        else if (i_Load_Latch)
            r_MDR <= r_Load_Ext;
    end

    assign o_Load_Data = r_MDR;

endmodule
