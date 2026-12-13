// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_TIMER
// Machine timer and software interrupt, memory mapped, CLINT layout.
//
//   + 0x0000   msip, bit 0, software interrupt
//   + 0x4000   mtimecmp bits 31:0
//   + 0x4004   mtimecmp bits 63:32
//   + 0xBFF8   mtime bits 31:0
//   + 0xBFFC   mtime bits 63:32
//   anything else in the 48 KB window reads 0 and ignores writes
//
// mtime counts up once every P_DIV clocks. o_MTIP is high while
// mtime >= mtimecmp, o_MSIP is msip bit 0. They go to RV_CSR_FILE
// i_IRQ_Hw bit 7 and bit 3.
//
// Reset: mtime 0, mtimecmp all ones (no timer interrupt until software
// sets it), msip 0.
//
// Bus: i_Sel comes from RV_BUS, which decodes the 48 KB window at
// 0x0200_0000. i_Addr is the byte offset inside it. The timer only
// writes when i_Sel and i_Write are both high, and reads give 0 while
// i_Sel is low. Byte enables are used, so sb and
// sh work. Writing one half of mtime keeps the other half, that clock
// the count does not move.

module RV_TIMER #(
    parameter [15:0] P_DIV  = 16'd1
) (
    input         i_Clk,
    input         i_Rst,
    input         i_Sel,
    input  [15:0] i_Addr,
    input  [31:0] i_Wdata,
    input  [3:0]  i_Byte_Enable,
    input         i_Write,
    output [31:0] o_Rdata,
    output        o_MTIP,
    output        o_MSIP
);
    localparam [15:0] c_MSIP     = 16'h0000;
    localparam [15:0] c_CMP_LO   = 16'h4000;
    localparam [15:0] c_CMP_HI   = 16'h4004;
    localparam [15:0] c_TIME_LO  = 16'hBFF8;
    localparam [15:0] c_TIME_HI  = 16'hBFFC;

    reg [63:0] r_Mtime;
    reg [63:0] r_Mtimecmp;
    reg        r_Msip;
    reg [15:0] r_Div;

    /* ---------- address decode ---------- */
    wire        w_In   = i_Sel;
    wire [15:0] w_Word = {i_Addr[15:2], 2'b00};
    wire        w_We   = i_Write & i_Sel;

    /* byte merge, keeps the bytes that are not written */
    wire [31:0] w_Mask = {{8{i_Byte_Enable[3]}}, {8{i_Byte_Enable[2]}},
                          {8{i_Byte_Enable[1]}}, {8{i_Byte_Enable[0]}}};

    wire w_Tick = (r_Div == (P_DIV - 16'd1));

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Mtime    <= 64'd0;
            r_Mtimecmp <= {64{1'b1}};
            r_Msip     <= 1'b0;
            r_Div      <= 16'd0;
        end
        else begin
            r_Div <= w_Tick ? 16'd0 : (r_Div + 16'd1);

            if (w_We && w_Word == c_TIME_LO)
                r_Mtime[31:0]  <= (r_Mtime[31:0] & ~w_Mask) | (i_Wdata & w_Mask);
            else if (w_We && w_Word == c_TIME_HI)
                r_Mtime[63:32] <= (r_Mtime[63:32] & ~w_Mask) | (i_Wdata & w_Mask);
            else if (w_Tick)
                r_Mtime <= r_Mtime + 64'd1;

            if (w_We && w_Word == c_CMP_LO)
                r_Mtimecmp[31:0]  <= (r_Mtimecmp[31:0] & ~w_Mask) | (i_Wdata & w_Mask);
            if (w_We && w_Word == c_CMP_HI)
                r_Mtimecmp[63:32] <= (r_Mtimecmp[63:32] & ~w_Mask) | (i_Wdata & w_Mask);

            if (w_We && w_Word == c_MSIP && i_Byte_Enable[0])
                r_Msip <= i_Wdata[0];
        end
    end

    /* ---------- read ---------- */
    assign o_Rdata = !w_In                 ? 32'b0 :
                     (w_Word == c_MSIP)    ? {31'b0, r_Msip} :
                     (w_Word == c_CMP_LO)  ? r_Mtimecmp[31:0] :
                     (w_Word == c_CMP_HI)  ? r_Mtimecmp[63:32] :
                     (w_Word == c_TIME_LO) ? r_Mtime[31:0] :
                     (w_Word == c_TIME_HI) ? r_Mtime[63:32] : 32'b0;

    assign o_MTIP = (r_Mtime >= r_Mtimecmp);
    assign o_MSIP = r_Msip;

endmodule
