// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_SPI
// SPI master, 8 bit transfers, memory mapped. Chip selects come from
// RV_GPIO, so code can hold CS low across a burst.
//
//   + 0x00   DATA    write starts a transfer (byte 0 only), ignored
//                           while busy. Read gives the last byte received.
//                           A read with i_Read clears DONE.
//   + 0x04   STATUS  0 BUSY   1 DONE, sticky, write 1 clears
//   + 0x08   CTRL    0 CPHA   1 CPOL   2 DONE IRQ enable   3 LSB first
//   + 0x0C   DIV     [15:0], each half of SCK lasts DIV + 1 clocks,
//                           so SCK = clock / (2 * (DIV + 1)).
//                           Reset 49 gives 400 kHz at 40 MHz for SD card init.
//
// CTRL and DIV writes are ignored while busy. SCK sits at CPOL when idle.
// A transfer is DIV + 1 clocks of setup, 16 SCK edges each DIV + 1 clocks
// apart, then DIV + 1 clocks of hold before BUSY drops, so CS can go high
// as soon as BUSY reads 0.
//
// CPHA 0  MOSI holds the first bit before the first edge, MISO is sampled
//         on leading edges and MOSI moves on trailing edges.
// CPHA 1  MOSI moves on leading edges and MISO is sampled on trailing edges.
//
// i_MISO is sampled straight into the shift register on the clock that
// makes the sample edge, half an SCK period after the device changed it.
// It is not synced, SCK comes from this clock so the timing is known.
//
// o_Busy is the BUSY bit, for RV_DMA so it waits without polling.
//
// i_Sel comes from RV_IO_DECODE, slot 3 at 0x1000_3000 by default.
// i_Addr is the byte offset inside the slot. Reads give 0 while
// i_Sel is low.

module RV_SPI #(
    parameter [15:0] P_DIV_RESET = 16'd49
) (
    input         i_Clk,
    input         i_Rst,
    input         i_Sel,
    input  [3:0]  i_Addr,
    input  [31:0] i_Wdata,
    input  [3:0]  i_Byte_Enable,
    input         i_Write,
    input         i_Read,
    input         i_MISO,
    output [31:0] o_Rdata,
    output        o_SCK,
    output        o_MOSI,
    output        o_IRQ,
    output        o_Busy
);
    localparam [1:0] c_DATA   = 2'd0;
    localparam [1:0] c_STATUS = 2'd1;
    localparam [1:0] c_CTRL   = 2'd2;
    localparam [1:0] c_DIV    = 2'd3;

    /* ---------- address decode ---------- */
    wire        w_In   = i_Sel;
    wire [1:0]  w_Word = i_Addr[3:2];
    wire        w_We   = i_Write & i_Sel;
    wire [31:0] w_Mask = {{8{i_Byte_Enable[3]}}, {8{i_Byte_Enable[2]}},
                          {8{i_Byte_Enable[1]}}, {8{i_Byte_Enable[0]}}};

    reg [3:0]  r_Ctrl;
    reg [15:0] r_Div;
    reg        r_Busy, r_Done, r_Sck;
    reg [4:0]  r_Edge;
    reg [15:0] r_Cnt;
    reg [7:0]  r_Tx, r_Rx;

    wire w_Cpha = r_Ctrl[0];
    wire w_Cpol = r_Ctrl[1];
    wire w_Lsb  = r_Ctrl[3];

    wire w_Start   = w_We && (w_Word == c_DATA) && i_Byte_Enable[0] && !r_Busy;
    wire w_Tick    = r_Busy && (r_Cnt == 16'd0);
    wire w_Finish  = w_Tick && (r_Edge == 5'd16);
    wire w_Do_Edge = w_Tick && (r_Edge != 5'd16);
    wire w_Leading = !r_Edge[0];
    wire w_Sample  = w_Do_Edge && (w_Leading != w_Cpha);
    wire w_Shift   = w_Do_Edge && (w_Leading == w_Cpha) && (r_Edge != 5'd0);
    wire w_Clr     = (i_Read && w_In && w_Word == c_DATA) ||
                     (w_We && w_Word == c_STATUS && i_Byte_Enable[0] && i_Wdata[1]);

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Ctrl <= 4'b0;
            r_Div  <= P_DIV_RESET;
            r_Busy <= 1'b0;
            r_Done <= 1'b0;
            r_Sck  <= 1'b0;
            r_Edge <= 5'd0;
            r_Cnt  <= 16'd0;
            r_Tx   <= 8'd0;
            r_Rx   <= 8'd0;
        end
        else begin
            if (w_We && !r_Busy && w_Word == c_CTRL && i_Byte_Enable[0])
                r_Ctrl <= i_Wdata[3:0];
            if (w_We && !r_Busy && w_Word == c_DIV)
                r_Div <= (r_Div & ~w_Mask[15:0]) | (i_Wdata[15:0] & w_Mask[15:0]);

            if (w_Finish)
                r_Done <= 1'b1;
            else if (w_Start || w_Clr)
                r_Done <= 1'b0;

            if (w_Start) begin
                r_Busy <= 1'b1;
                r_Edge <= 5'd0;
                r_Cnt  <= r_Div;
                r_Tx   <= i_Wdata[7:0];
                r_Sck  <= w_Cpol;
            end
            else if (w_Finish)
                r_Busy <= 1'b0;
            else if (w_Tick) begin
                r_Cnt  <= r_Div;
                r_Edge <= r_Edge + 5'd1;
                r_Sck  <= !r_Sck;
            end
            else if (r_Busy)
                r_Cnt <= r_Cnt - 16'd1;

            if (w_Sample)
                r_Rx <= w_Lsb ? {i_MISO, r_Rx[7:1]} : {r_Rx[6:0], i_MISO};
            if (w_Shift)
                r_Tx <= w_Lsb ? {1'b0, r_Tx[7:1]} : {r_Tx[6:0], 1'b0};
        end
    end

    /* ---------- read ---------- */
    reg [31:0] t_Rd;
    always @(*) begin
        t_Rd = 32'b0;
        if (w_In) begin
            case (w_Word)
                c_DATA:   t_Rd = {24'b0, r_Rx};
                c_STATUS: t_Rd = {30'b0, r_Done, r_Busy};
                c_CTRL:   t_Rd = {28'b0, r_Ctrl};
                default:  t_Rd = {16'b0, r_Div};
            endcase
        end
    end

    assign o_Rdata = t_Rd;
    assign o_SCK   = r_Busy ? r_Sck : w_Cpol;
    assign o_MOSI  = w_Lsb ? r_Tx[0] : r_Tx[7];
    assign o_IRQ   = r_Ctrl[2] && r_Done;
    assign o_Busy = r_Busy;
endmodule
