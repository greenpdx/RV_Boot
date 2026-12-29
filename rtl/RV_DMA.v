// RV_DMA
// Two channel DMA. Each channel (RV_DMA_CH) moves memory to memory, flash
// to memory, memory to flash (page program, sector erase), memory to the
// IO SPI and the IO SPI to memory, or zeroes memory. Both channels are
// the same and can run at once. After reset both are idle and the flash
// pins are idle (CS_N high, SCK low).
//
// Registers, i_Sel from RV_IO_DECODE (slot 4, 0x1000_4000), 64 byte
// window, word access, i_Addr[1:0] is not used
//   0x00  CH0 SRC     source address
//   0x04  CH0 DST     destination address
//   0x08  CH0 LEN     [23:0] bytes, or sectors for ERASE
//   0x0C  CH0 CTRL    [3:0] MODE  [4] CRC on  [5] IRQ on  [6] TRG
//                     [7] BURST  [15:8] FILL  [23:16] CMD
//                     [31] write 1 starts, reads as BUSY
//   0x10  CH0 STATUS  [0] BUSY  [1] DONE  [2] ERROR  [7:4] error code,
//                     write 1 to bit 1 or 2 clears it
//   0x14  CH0 CRC     [15:0] CRC-16/CCITT-FALSE, set 0xFFFF before a start
//   0x18  CH0 LEFT    [23:0] bytes (or sectors) left, read only
//   0x1C  CH0 CNT     [15:0] bursts for BURST, reads bursts left
//   0x20 to 0x3C      CH1, the same eight registers
//   Every other offset reads 0, writes to it are ignored.
// Modes  1 COPY  2 FLASH_RD  4 FLASH_PG  5 ERASE  6 MEM_SPI  7 SPI_MEM
//        9 ZERO. Any other mode ends with error 4 and moves nothing.
// See RV_DMA_CH for the modes, the bursts and the error codes.
//
// Bursts  BURST makes a SPI_MEM transfer CNT framed bursts: chip select
//       (o_CS_Force high pulls the device's CS GPIO low), the CMD byte,
//       LEN read bytes to DST, chip select off. With TRG each burst
//       waits for a rising edge of i_Trig (a sensor's data-ready pin,
//       synced here), so a sensor is sampled with no core work at all.
//
// Bus master  o_M_* asks for the system bus. The SoC gives i_M_Gnt for
//       the clocks this block owns the bus. An access ends on a clock
//       with i_M_Gnt and i_M_Ready, i_M_Err (with i_M_Gnt) is a bus
//       error. The two channels take turns, a channel keeps the bus
//       until its access ends, then the other one goes first.
// Flash  one byte engine (RV_DMA_FLASH) on the flash pins. The first
//       channel to ask owns it until its transfer ends.
// SPI   the IO SPI (RV_SPI, data register at P_SPI_ADDR) is reached over
//       the bus. The first channel to ask owns it until its transfer
//       ends. i_Spi_Busy is the SPI BUSY bit, so no bus clock is spent
//       polling.
// o_IRQ  a channel that ended (DONE or ERROR) with its IRQ bit on. It
//       stays high until software clears DONE and ERROR.
//
// Parameters
//   P_DIV       flash SCK half period is P_DIV + 1 clocks
//   P_SPI_ADDR  bus address of the RV_SPI data register
//   P_DMA_BASE  bus address of this register window. A channel never
//               reads or writes the 4 KB there (error 13).

module RV_DMA #(
    parameter [15:0] P_DIV      = 16'd0,
    parameter [31:0] P_SPI_ADDR = 32'h1000_3000,
    parameter [31:0] P_DMA_BASE = 32'h1000_4000
) (
    input         i_Clk,
    input         i_Rst,
    input         i_Sel,
    /* verilator lint_off UNUSEDSIGNAL */
    input  [7:0]  i_Addr,           // [1:0] not used, word registers
    /* verilator lint_on UNUSEDSIGNAL */
    input  [31:0] i_Wdata,
    input         i_Write,
    output [31:0] o_Rdata,
    output        o_M_Req,
    output [31:0] o_M_Addr,
    output        o_M_Write,
    output [31:0] o_M_Wdata,
    output [3:0]  o_M_BE,
    input         i_M_Gnt,
    input         i_M_Ready,
    input         i_M_Err,
    input  [31:0] i_M_Rdata,
    input         i_Flash_MISO,
    output        o_Flash_SCK,
    output        o_Flash_CS_N,
    output        o_Flash_MOSI,
    input         i_Spi_Busy,
    input         i_Trig,          // burst trigger pin, synced here
    output        o_CS_Force,      // a channel wants the device CS low
    output        o_IRQ
);
    /* ---------- channel wires ---------- */
    wire        c0_Breq, c0_Bwr, c0_Freq, c0_Go, c0_Last, c0_Rel, c0_Sreq, c0_IRQ;
    wire        c1_Breq, c1_Bwr, c1_Freq, c1_Go, c1_Last, c1_Rel, c1_Sreq, c1_IRQ;
    wire        c0_CS, c1_CS;

    /* ---------- the trigger pin, two flip-flops ---------- */
    reg  [1:0]  r_Trig_Sync;
    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) r_Trig_Sync <= 2'b00;
        else       r_Trig_Sync <= {r_Trig_Sync[0], i_Trig};
    end
    wire [31:0] c0_Baddr, c0_Bwdata, c1_Baddr, c1_Bwdata, c0_Rdata, c1_Rdata;
    wire [3:0]  c0_BE, c1_BE;
    wire [7:0]  c0_Tx, c1_Tx;
    wire        f_Busy, f_Done;
    wire [7:0]  f_Rx;

    /* ---------- register select ---------- */
    wire w_Ch0 = i_Sel && (i_Addr[7:5] == 3'd0);
    wire w_Ch1 = i_Sel && (i_Addr[7:5] == 3'd1);
    assign o_Rdata = w_Ch0 ? c0_Rdata : w_Ch1 ? c1_Rdata : 32'h0;

    /* ---------- bus arbiter between the channels ---------- */
    reg  r_Bus_Own;                       /* 0 channel 0 first, 1 channel 1 first */
    /* The pick is made from what the channels want (w_Bus in RV_DMA_CH), not from their requests:
       a request waits for the channel's window check, and the address on the bus would wait with
       it. Only the picked channel's request goes out. A channel whose access the check denies is
       picked for that one clock (no request; it goes to its error state) and the other waits. */
    wire c0_Bwant, c1_Bwant;
    wire w_Pick = r_Bus_Own ? (c1_Bwant ? 1'b1 : 1'b0) : (c0_Bwant ? 1'b0 : 1'b1);
    wire w_Req  = w_Pick ? c1_Breq : c0_Breq;
    wire w_End  = i_M_Gnt && (i_M_Ready || i_M_Err);
    assign o_M_Req   = w_Req;
    assign o_M_Addr  = w_Pick ? c1_Baddr  : c0_Baddr;
    assign o_M_Write = w_Pick ? c1_Bwr    : c0_Bwr;
    assign o_M_Wdata = w_Pick ? c1_Bwdata : c0_Bwdata;
    assign o_M_BE    = w_Pick ? c1_BE     : c0_BE;
    wire c0_Bdone = i_M_Gnt && i_M_Ready && !w_Pick && c0_Breq;
    wire c1_Bdone = i_M_Gnt && i_M_Ready &&  w_Pick && c1_Breq;
    wire c0_Berr  = i_M_Gnt && i_M_Err   && !w_Pick && c0_Breq;
    wire c1_Berr  = i_M_Gnt && i_M_Err   &&  w_Pick && c1_Breq;

    /* ---------- flash and SPI owners ---------- */
    reg r_F_Busy, r_F_Who, r_S_Busy, r_S_Who;
    wire f_Gnt0 = r_F_Busy && !r_F_Who;
    wire f_Gnt1 = r_F_Busy &&  r_F_Who;
    wire s_Gnt0 = r_S_Busy && !r_S_Who;
    wire s_Gnt1 = r_S_Busy &&  r_S_Who;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Bus_Own <= 1'b0;
            r_F_Busy  <= 1'b0;
            r_F_Who   <= 1'b0;
            r_S_Busy  <= 1'b0;
            r_S_Who   <= 1'b0;
        end
        else begin
            /* bus, the one that just finished goes last */
            if (w_Req)
                r_Bus_Own <= w_End ? !w_Pick : w_Pick;

            /* flash engine owner */
            if (!r_F_Busy) begin
                if (c0_Freq)      begin r_F_Busy <= 1'b1; r_F_Who <= 1'b0; end
                else if (c1_Freq) begin r_F_Busy <= 1'b1; r_F_Who <= 1'b1; end
            end
            else if (r_F_Who ? !c1_Freq : !c0_Freq)
                r_F_Busy <= 1'b0;

            /* IO SPI owner */
            if (!r_S_Busy) begin
                if (c0_Sreq)      begin r_S_Busy <= 1'b1; r_S_Who <= 1'b0; end
                else if (c1_Sreq) begin r_S_Busy <= 1'b1; r_S_Who <= 1'b1; end
            end
            else if (r_S_Who ? !c1_Sreq : !c0_Sreq)
                r_S_Busy <= 1'b0;
        end
    end

    /* ---------- flash byte engine ---------- */
    RV_DMA_FLASH #(.P_DIV(P_DIV)) u_flash (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_Go(f_Gnt1 ? c1_Go : (f_Gnt0 & c0_Go)),
        .i_Tx(f_Gnt1 ? c1_Tx : c0_Tx),
        .i_Last(f_Gnt1 ? c1_Last : c0_Last),
        .i_Release(f_Gnt1 ? c1_Rel : (f_Gnt0 & c0_Rel)),
        .i_MISO(i_Flash_MISO),
        .o_SCK(o_Flash_SCK), .o_CS_N(o_Flash_CS_N), .o_MOSI(o_Flash_MOSI),
        .o_Busy(f_Busy), .o_Done(f_Done), .o_Rx(f_Rx)
    );

    /* ---------- channels ---------- */
    RV_DMA_CH #(.P_SPI_ADDR(P_SPI_ADDR), .P_DMA_BASE(P_DMA_BASE)) u_ch0 (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_Reg_Write(i_Write & w_Ch0), .i_Reg_Idx(i_Addr[4:2]), .i_Reg_Wdata(i_Wdata), .o_Reg_Rdata(c0_Rdata),
        .o_Bus_Req(c0_Breq), .o_Bus_Want(c0_Bwant), .o_Bus_Addr(c0_Baddr), .o_Bus_Write(c0_Bwr), .o_Bus_Wdata(c0_Bwdata), .o_Bus_BE(c0_BE),
        .i_Bus_Done(c0_Bdone), .i_Bus_Err(c0_Berr), .i_Bus_Rdata(i_M_Rdata),
        .o_F_Req(c0_Freq), .i_F_Gnt(f_Gnt0), .i_F_Busy(f_Busy), .i_F_Done(f_Done & f_Gnt0), .i_F_Rx(f_Rx),
        .o_F_Go(c0_Go), .o_F_Tx(c0_Tx), .o_F_Last(c0_Last), .o_F_Release(c0_Rel),
        .o_S_Req(c0_Sreq), .i_S_Gnt(s_Gnt0), .i_Spi_Busy(i_Spi_Busy),
        .i_Trig_S(r_Trig_Sync[1]), .o_CS_Force(c0_CS),
        .o_IRQ(c0_IRQ)
    );

    RV_DMA_CH #(.P_SPI_ADDR(P_SPI_ADDR), .P_DMA_BASE(P_DMA_BASE)) u_ch1 (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_Reg_Write(i_Write & w_Ch1), .i_Reg_Idx(i_Addr[4:2]), .i_Reg_Wdata(i_Wdata), .o_Reg_Rdata(c1_Rdata),
        .o_Bus_Req(c1_Breq), .o_Bus_Want(c1_Bwant), .o_Bus_Addr(c1_Baddr), .o_Bus_Write(c1_Bwr), .o_Bus_Wdata(c1_Bwdata), .o_Bus_BE(c1_BE),
        .i_Bus_Done(c1_Bdone), .i_Bus_Err(c1_Berr), .i_Bus_Rdata(i_M_Rdata),
        .o_F_Req(c1_Freq), .i_F_Gnt(f_Gnt1), .i_F_Busy(f_Busy), .i_F_Done(f_Done & f_Gnt1), .i_F_Rx(f_Rx),
        .o_F_Go(c1_Go), .o_F_Tx(c1_Tx), .o_F_Last(c1_Last), .o_F_Release(c1_Rel),
        .o_S_Req(c1_Sreq), .i_S_Gnt(s_Gnt1), .i_Spi_Busy(i_Spi_Busy),
        .i_Trig_S(r_Trig_Sync[1]), .o_CS_Force(c1_CS),
        .o_IRQ(c1_IRQ)
    );

    assign o_CS_Force = c0_CS | c1_CS;
    assign o_IRQ      = c0_IRQ | c1_IRQ;
endmodule
