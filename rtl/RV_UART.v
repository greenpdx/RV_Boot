// verilator lint_off WIDTHTRUNC
// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_UART
// Serial port, 8 data bits, no parity, 1 stop bit, memory mapped.
// TX FIFO of P_TX_DEPTH bytes (4 in the chip, a power of 2 up to 16) and a
// 16 byte RX FIFO, RTS and CTS flow control.
//
//   + 0x00   DATA    write pushes a byte to TX (byte 0 only),
//                           read gives the oldest RX byte in [7:0] and
//                           bit 31 set when RX is empty. A read pops RX.
//   + 0x04   STATUS  read only except write 1 to clear bits 5 and 6
//                    0 TX full       1 TX empty      2 TX idle (FIFO and shifter)
//                    3 RX has data   4 RX full       5 RX overrun, sticky
//                    6 frame error, sticky           7 CTS active (remote ready)
//                    12:8 RX count   20:16 TX count
//   + 0x08   CTRL    0 RX IRQ enable   1 TX empty IRQ enable
//                           2 error IRQ enable  3 flow control enable
//                           4 loopback, TX goes to RX inside, pin TX stays high
//   + 0x0C   BAUD    [15:0] divider, one bit lasts DIV + 1 clocks,
//                           so DIV = clock / baud - 1. 40 MHz and 115200 is 346.
//
// A read pops RX only with i_Read high, which is the core load done
// strobe, so a fetch or a stall never loses a byte. A write to DATA when
// TX is full is dropped, check bit 0 first.
//
// Flow control, when CTRL bit 3 is set
//   o_RTS_N goes high (stop sending) once the RX FIFO holds P_RTS_LEVEL
//   bytes or more, and low again when it drains below that.
//   A new TX byte starts only while i_CTS_N is low. A byte already being
//   sent always finishes. With flow control off o_RTS_N stays low and CTS
//   is ignored.
//
// RX samples the middle of each bit, checks the start bit again at half
// a bit to reject glitches, and drops a byte with a bad stop bit (frame
// error). A good byte arriving with RX full is dropped and sets overrun.
// i_RX and i_CTS_N go through two flip-flops first.
//
// i_Sel comes from RV_IO_DECODE, slot 1 (0x1000_1000) for UART0 and
// slot 2 (0x1000_2000) for UART1. i_Addr is the byte offset inside it.
// Reads give 0 while i_Sel is low.

module RV_UART #(
    parameter [15:0] P_DIV_RESET  = 16'd346,
    parameter [4:0]  P_CTRL_RESET = 5'b00000,
    parameter [4:0]  P_RTS_LEVEL  = 5'd12,
    parameter [4:0]  P_TX_DEPTH   = 5'd4
) (
    input         i_Clk,
    input         i_Rst,
    input         i_Sel,
    input  [3:0]  i_Addr,
    input  [31:0] i_Wdata,
    input  [3:0]  i_Byte_Enable,
    input         i_Write,
    input         i_Read,
    input         i_RX,
    input         i_CTS_N,
    output [31:0] o_Rdata,
    output        o_TX,
    output        o_RTS_N,
    output        o_IRQ
);
    localparam [1:0] c_DATA   = 2'd0;
    localparam [1:0] c_STATUS = 2'd1;
    localparam [1:0] c_CTRL   = 2'd2;
    localparam [1:0] c_BAUD   = 2'd3;

    localparam [1:0] RX_IDLE  = 2'd0;
    localparam [1:0] RX_START = 2'd1;
    localparam [1:0] RX_DATA  = 2'd2;
    localparam [1:0] RX_STOP  = 2'd3;

    /* ---------- address decode ---------- */
    wire        w_In   = i_Sel;
    wire [1:0]  w_Word = i_Addr[3:2];
    wire        w_We   = i_Write & i_Sel;
    wire [31:0] w_Mask = {{8{i_Byte_Enable[3]}}, {8{i_Byte_Enable[2]}},
                          {8{i_Byte_Enable[1]}}, {8{i_Byte_Enable[0]}}};

    /* ---------- registers ---------- */
    reg [4:0]  r_Ctrl;
    reg [15:0] r_Div;
    reg        r_Overrun, r_Frame_Err;
    reg        r_Cts1, r_Cts2, r_Rx1, r_Rx2;
    reg        r_RTS_N;

    wire w_Flow = r_Ctrl[3];
    wire w_Loop = r_Ctrl[4];

    /* ---------- TX FIFO ---------- */
    reg [7:0] r_Tx_Mem [0:P_TX_DEPTH-1];
    reg [3:0] r_Tx_Rp, r_Tx_Wp;
    reg [4:0] r_Tx_Count;
    wire [4:0] w_Tx_Mask  = P_TX_DEPTH - 5'd1;
    wire      w_Tx_Empty = (r_Tx_Count == 5'd0);
    wire      w_Tx_Full  = (r_Tx_Count == P_TX_DEPTH);
    wire      w_Tx_Push  = w_We && (w_Word == c_DATA) && i_Byte_Enable[0] && !w_Tx_Full;

    /* ---------- TX shifter ---------- */
    reg        r_Tx_Busy;
    reg [9:0]  r_Tx_Shift;
    reg [3:0]  r_Tx_Bit;
    reg [15:0] r_Tx_Cnt;
    wire       w_Tx_Last  = r_Tx_Busy && (r_Tx_Cnt == 16'd0) && (r_Tx_Bit == 4'd9);
    wire       w_Cts_Ok   = !w_Flow || !r_Cts2;
    wire       w_Tx_Start = (!r_Tx_Busy || w_Tx_Last) && !w_Tx_Empty && w_Cts_Ok;
    wire       w_Tx_Line  = r_Tx_Busy ? r_Tx_Shift[0] : 1'b1;

    /* ---------- RX FIFO ---------- */
    reg [7:0] r_Rx_Mem [0:15];
    reg [3:0] r_Rx_Rp, r_Rx_Wp;
    reg [4:0] r_Rx_Count;
    wire      w_Rx_Empty = (r_Rx_Count == 5'd0);
    wire      w_Rx_Full  = (r_Rx_Count == 5'd16);
    wire      w_Rx_Pop   = i_Read && w_In && (w_Word == c_DATA) && !w_Rx_Empty;

    /* ---------- RX receiver ---------- */
    reg [1:0]  r_Rx_State;
    reg [15:0] r_Rx_Cnt;
    reg [2:0]  r_Rx_Bit;
    reg [7:0]  r_Rx_Shift;
    wire       w_Rx_In   = w_Loop ? w_Tx_Line : r_Rx2;
    wire       w_Rx_Done = (r_Rx_State == RX_STOP) && (r_Rx_Cnt == 16'd0);
    wire       w_Rx_Good = w_Rx_Done && w_Rx_In;
    wire       w_Rx_Push = w_Rx_Good && !w_Rx_Full;

    wire w_Clr_Err = w_We && (w_Word == c_STATUS) && i_Byte_Enable[0];

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Ctrl      <= P_CTRL_RESET;
            r_Div       <= P_DIV_RESET;
            r_Overrun   <= 1'b0;
            r_Frame_Err <= 1'b0;
            r_Cts1      <= 1'b1;
            r_Cts2      <= 1'b1;
            r_Rx1       <= 1'b1;
            r_Rx2       <= 1'b1;
            r_RTS_N     <= 1'b1;
            r_Tx_Rp     <= 4'd0;
            r_Tx_Wp     <= 4'd0;
            r_Tx_Count  <= 5'd0;
            r_Tx_Busy   <= 1'b0;
            r_Tx_Shift  <= 10'h3FF;
            r_Tx_Bit    <= 4'd0;
            r_Tx_Cnt    <= 16'd0;
            r_Rx_Rp     <= 4'd0;
            r_Rx_Wp     <= 4'd0;
            r_Rx_Count  <= 5'd0;
            r_Rx_State  <= RX_IDLE;
            r_Rx_Cnt    <= 16'd0;
            r_Rx_Bit    <= 3'd0;
            r_Rx_Shift  <= 8'd0;
        end
        else begin
            r_Cts1 <= i_CTS_N;
            r_Cts2 <= r_Cts1;
            r_Rx1  <= i_RX;
            r_Rx2  <= r_Rx1;
            r_RTS_N <= w_Flow && (r_Rx_Count >= P_RTS_LEVEL);

            /* control registers */
            if (w_We && w_Word == c_CTRL && i_Byte_Enable[0])
                r_Ctrl <= i_Wdata[4:0];
            if (w_We && w_Word == c_BAUD)
                r_Div <= (r_Div & ~w_Mask[15:0]) | (i_Wdata[15:0] & w_Mask[15:0]);

            /* sticky errors, a new error beats a clear */
            r_Overrun   <= (r_Overrun   && !(w_Clr_Err && i_Wdata[5])) || (w_Rx_Good && w_Rx_Full);
            r_Frame_Err <= (r_Frame_Err && !(w_Clr_Err && i_Wdata[6])) || (w_Rx_Done && !w_Rx_In);

            /* TX FIFO */
            if (w_Tx_Push) begin
                r_Tx_Mem[r_Tx_Wp] <= i_Wdata[7:0];
                r_Tx_Wp <= (r_Tx_Wp + 4'd1) & w_Tx_Mask[3:0];
            end
            if (w_Tx_Start)
                r_Tx_Rp <= (r_Tx_Rp + 4'd1) & w_Tx_Mask[3:0];
            if (w_Tx_Push && !w_Tx_Start)
                r_Tx_Count <= r_Tx_Count + 5'd1;
            else if (!w_Tx_Push && w_Tx_Start)
                r_Tx_Count <= r_Tx_Count - 5'd1;

            /* TX shifter */
            if (w_Tx_Start) begin
                r_Tx_Busy  <= 1'b1;
                r_Tx_Shift <= {1'b1, r_Tx_Mem[r_Tx_Rp], 1'b0};
                r_Tx_Bit   <= 4'd0;
                r_Tx_Cnt   <= r_Div;
            end
            else if (r_Tx_Busy) begin
                if (r_Tx_Cnt == 16'd0) begin
                    if (r_Tx_Bit == 4'd9)
                        r_Tx_Busy <= 1'b0;
                    else begin
                        r_Tx_Shift <= {1'b1, r_Tx_Shift[9:1]};
                        r_Tx_Bit   <= r_Tx_Bit + 4'd1;
                        r_Tx_Cnt   <= r_Div;
                    end
                end
                else
                    r_Tx_Cnt <= r_Tx_Cnt - 16'd1;
            end

            /* RX FIFO */
            if (w_Rx_Push) begin
                r_Rx_Mem[r_Rx_Wp] <= r_Rx_Shift;
                r_Rx_Wp <= r_Rx_Wp + 4'd1;
            end
            if (w_Rx_Pop)
                r_Rx_Rp <= r_Rx_Rp + 4'd1;
            if (w_Rx_Push && !w_Rx_Pop)
                r_Rx_Count <= r_Rx_Count + 5'd1;
            else if (!w_Rx_Push && w_Rx_Pop)
                r_Rx_Count <= r_Rx_Count - 5'd1;

            /* RX receiver */
            case (r_Rx_State)
                RX_IDLE: begin
                    if (!w_Rx_In) begin
                        r_Rx_State <= RX_START;
                        r_Rx_Cnt   <= {1'b0, r_Div[15:1]};
                    end
                end
                RX_START: begin
                    if (r_Rx_Cnt == 16'd0) begin
                        if (!w_Rx_In) begin
                            r_Rx_State <= RX_DATA;
                            r_Rx_Cnt   <= r_Div;
                            r_Rx_Bit   <= 3'd0;
                        end
                        else
                            r_Rx_State <= RX_IDLE;
                    end
                    else
                        r_Rx_Cnt <= r_Rx_Cnt - 16'd1;
                end
                RX_DATA: begin
                    if (r_Rx_Cnt == 16'd0) begin
                        r_Rx_Shift <= {w_Rx_In, r_Rx_Shift[7:1]};
                        r_Rx_Cnt   <= r_Div;
                        if (r_Rx_Bit == 3'd7)
                            r_Rx_State <= RX_STOP;
                        else
                            r_Rx_Bit <= r_Rx_Bit + 3'd1;
                    end
                    else
                        r_Rx_Cnt <= r_Rx_Cnt - 16'd1;
                end
                default: begin
                    if (r_Rx_Cnt == 16'd0)
                        r_Rx_State <= RX_IDLE;
                    else
                        r_Rx_Cnt <= r_Rx_Cnt - 16'd1;
                end
            endcase
        end
    end

    /* ---------- read ---------- */
    wire w_Tx_Idle = w_Tx_Empty && !r_Tx_Busy;
    wire [31:0] w_Status = {11'b0, r_Tx_Count, 3'b0, r_Rx_Count, !r_Cts2, r_Frame_Err, r_Overrun,
                            w_Rx_Full, !w_Rx_Empty, w_Tx_Idle, w_Tx_Empty, w_Tx_Full};
    reg [31:0] t_Rd;
    always @(*) begin
        t_Rd = 32'b0;
        if (w_In) begin
            case (w_Word)
                c_DATA:   t_Rd = {w_Rx_Empty, 23'b0, w_Rx_Empty ? 8'h00 : r_Rx_Mem[r_Rx_Rp]};
                c_STATUS: t_Rd = w_Status;
                c_CTRL:   t_Rd = {27'b0, r_Ctrl};
                default:  t_Rd = {16'b0, r_Div};
            endcase
        end
    end

    assign o_Rdata = t_Rd;
    assign o_TX    = w_Loop ? 1'b1 : w_Tx_Line;
    assign o_RTS_N = r_RTS_N;
    assign o_IRQ   = (r_Ctrl[0] && !w_Rx_Empty) || (r_Ctrl[1] && w_Tx_Empty) ||
                     (r_Ctrl[2] && (r_Overrun || r_Frame_Err));
endmodule
