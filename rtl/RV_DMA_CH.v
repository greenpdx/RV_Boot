// RV_DMA_CH
// One DMA channel for RV_DMA. Holds its registers and runs one transfer
// at a time. It asks RV_DMA for the bus, the flash byte engine and the
// IO SPI, and holds the flash or SPI until the transfer ends.
//
// Registers (word index from RV_DMA)
//   0 SRC     source address, moves as the transfer runs
//   1 DST     destination address, moves as the transfer runs
//   2 LEN     [23:0] bytes, or sectors for ERASE
//   3 CTRL    [3:0] MODE  [4] CRC on  [5] IRQ on  [6] TRG  [7] BURST
//             [15:8] FILL byte  [23:16] CMD byte
//             [31] write 1 starts, reads as BUSY. Other bits read 0.
//   4 STATUS  [0] BUSY  [1] DONE  [2] ERROR  [7:4] error code,
//             write 1 to bit 1 or 2 clears it, a start clears both
//   5 CRC     [15:0] CRC-16/CCITT-FALSE, set it (0xFFFF) before a start
//   6 LEFT    [23:0] bytes (or sectors) left, read only
//   7 CNT     [15:0] bursts, for BURST. Reads bursts left, 0 when done.
// SRC, DST, LEN, CTRL, CRC and CNT writes are ignored while BUSY.
//
// Modes
//   1 COPY      memory to memory, words. SRC, DST, LEN word aligned.
//   2 FLASH_RD  flash SRC[23:0] to memory DST, DST and LEN word aligned.
//   4 FLASH_PG  memory SRC to flash DST, bytes. Write enable, page
//               program, a new page program at each 256 byte page edge,
//               status poll until the flash is ready.
//   5 ERASE     LEN 4 KB sectors from flash DST, each write enable,
//               sector erase 0x20, status poll.
//   6 MEM_SPI   memory SRC bytes out the IO SPI, read bytes dropped.
//   7 SPI_MEM   FILL out the IO SPI, read bytes to memory DST.
//   9 ZERO      writes LEN bytes of zero words from DST, DST and LEN word
//               aligned.
//   Modes 0, 3, 8 and 10 to 15 do not exist: a start ends at once with
//   error 4 and no bus or flash traffic.
// The SPI chip select is a GPIO, software sets it before the start.
// CRC on adds every byte moved (modes 2, 4, 6, 7) to CRC.
//
// Bursts (BURST, SPI_MEM only, any other mode with BURST is error 4,
// and so is CNT 0)
//   The transfer is CNT bursts. Each burst drives o_CS_Force high (the
//   SoC pulls the device's chip select GPIO low with it), sends the CMD
//   byte out the IO SPI with its answer dropped, moves LEN bytes to DST
//   as SPI_MEM does (FILL out, read bytes to memory, CRC over the stored
//   bytes only), then drops o_CS_Force. DST moves on across bursts, so
//   CNT bursts of LEN land in one run at DST. With TRG each burst first
//   waits for a rising edge of i_Trig_S (a sensor's data-ready): edges
//   are latched while a burst runs, edges before the start are not.
//   Without TRG the bursts run back to back, CS high for ~4 clocks
//   between them. CNT counts down as the bursts end and reads 0 when the
//   transfer is done; it is kept across errors for the record.
//
// Flash commands  READ 0x03, WREN 0x06, PP 0x02, SE 0x20, RDSR 0x05, each
//   with a 24 bit address high byte first. Reads take the address from
//   SRC, program and erase from DST.
//
// Error codes
//   4  bad mode or arguments (length 0, an address or length that is not
//      word aligned where the mode needs it), or a state that is no state
//   5  bus error (no device answers the address)
//  13  an address in the RV_DMA register window (P_DMA_BASE, 4 KB): the
//      DMA never reaches its own registers. Nothing is read or written.
//   The other codes are not used.

module RV_DMA_CH #(
    parameter [31:0] P_SPI_ADDR = 32'h1000_3000,   // RV_SPI data register
    parameter [31:0] P_DMA_BASE = 32'h1000_4000    // RV_DMA register window
) (
    input         i_Clk,
    input         i_Rst,
    input         i_Reg_Write,
    input  [2:0]  i_Reg_Idx,
    input  [31:0] i_Reg_Wdata,
    output reg [31:0] o_Reg_Rdata,
    output        o_Bus_Req,
    output        o_Bus_Want,      // wants the bus this clock, before the window check
    output [31:0] o_Bus_Addr,
    output        o_Bus_Write,
    output [31:0] o_Bus_Wdata,
    output [3:0]  o_Bus_BE,
    input         i_Bus_Done,
    input         i_Bus_Err,
    input  [31:0] i_Bus_Rdata,
    output        o_F_Req,
    input         i_F_Gnt,
    input         i_F_Busy,
    input         i_F_Done,
    input  [7:0]  i_F_Rx,
    output        o_F_Go,
    output [7:0]  o_F_Tx,
    output        o_F_Last,
    output        o_F_Release,
    output        o_S_Req,
    input         i_S_Gnt,
    input         i_Spi_Busy,
    input         i_Trig_S,       // burst trigger, already on this clock
    output        o_CS_Force,     // pull the device chip select low
    output        o_IRQ
);
    localparam [3:0] M_COPY = 4'd1, M_FRD = 4'd2, M_FPG = 4'd4, M_ERASE = 4'd5,
                     M_MSPI = 4'd6, M_SPIM = 4'd7, M_ZERO = 4'd9;

    /* 21 to 31 are no states */
    localparam [4:0] S_IDLE  = 5'd0,  S_START = 5'd1,  S_FREQ  = 5'd2,  S_FCMD  = 5'd3,
                     S_FDAT  = 5'd4,  S_WR    = 5'd5,  S_RD    = 5'd6,  S_FPB   = 5'd7,
                     S_WREN  = 5'd8,  S_POLLC = 5'd9,  S_POLLR = 5'd10, S_SREQ  = 5'd11,
                     S_SW    = 5'd12, S_SW1   = 5'd13, S_SWAIT = 5'd14, S_SRD   = 5'd15,
                     S_WRB   = 5'd16, S_FIN   = 5'd17, S_ERR   = 5'd18, S_ZERO  = 5'd19,
                     S_TRIG  = 5'd20;

    reg [31:0] r_Src, r_Dst, r_Word;
    reg [23:0] r_Len, r_Left;
    reg [3:0]  r_Mode, r_Code, r_Set_Code;
    reg        r_Crc_En, r_Ie, r_Done, r_Err, r_Wait, r_FReq, r_SReq;
    reg [7:0]  r_Fill;
    reg [15:0] r_Crc;
    reg [4:0]  r_State;
    reg [1:0]  r_B;                 /* byte of the word, flash reads */
    reg [2:0]  r_Cmd_N;             /* command bytes still to send, 4 to 1 */
    reg        r_Trg, r_Burst;      /* CTRL [6] and [7] */
    reg [7:0]  r_Cmd;               /* the burst command byte */
    reg [15:0] r_Cnt;               /* bursts left */
    reg        r_CS;                /* chip select forced low */
    reg        r_Hdr;               /* the next SPI byte is the command */
    reg        r_Trig_D, r_Trig_P;  /* trigger last value, latched edge */

    wire w_Busy = (r_State != S_IDLE);

    /* ---------- byte selects ---------- */
    wire [7:0]  w_Src_Byte = (r_Src[1:0] == 2'd0) ? r_Word[7:0]   :
                             (r_Src[1:0] == 2'd1) ? r_Word[15:8]  :
                             (r_Src[1:0] == 2'd2) ? r_Word[23:16] : r_Word[31:24];
    wire [31:0] w_New_Word = {i_F_Rx, r_Word[31:8]};          /* flash bytes come low byte first */
    wire [3:0]  w_Dst_BE   = (r_Dst[1:0] == 2'd0) ? 4'b0001 :
                             (r_Dst[1:0] == 2'd1) ? 4'b0010 :
                             (r_Dst[1:0] == 2'd2) ? 4'b0100 : 4'b1000;

    /* ---------- flash byte requests ---------- */
    wire w_FByte = (r_State == S_FCMD) || (r_State == S_FDAT) || (r_State == S_FPB) ||
                   (r_State == S_WREN) || (r_State == S_POLLC) || (r_State == S_POLLR);
    /* a flash command is its code, then 3 address bytes, high byte first.
       Reads take the address from SRC, program and erase from DST. */
    wire        w_Rd_Mode  = (r_Mode == M_FRD);
    wire [7:0]  w_Cmd_Op   = w_Rd_Mode ? 8'h03 : (r_Mode == M_ERASE) ? 8'h20 : 8'h02;
    wire [23:0] w_Cmd_Ad   = w_Rd_Mode ? r_Src[23:0] : r_Dst[23:0];
    wire [7:0]  w_Cmd_Byte = (r_Cmd_N == 3'd4) ? w_Cmd_Op :
                             (r_Cmd_N == 3'd3) ? w_Cmd_Ad[23:16] :
                             (r_Cmd_N == 3'd2) ? w_Cmd_Ad[15:8] : w_Cmd_Ad[7:0];

    reg [7:0] t_FTx;
    reg       t_FLast;
    always @(*) begin
        t_FTx   = 8'h00;
        t_FLast = 1'b0;
        case (r_State)
            S_FCMD:  begin t_FTx = w_Cmd_Byte; t_FLast = (r_Mode == M_ERASE) && (r_Cmd_N == 3'd1); end
            S_FDAT:  t_FLast = (r_Left == 24'd1);
            S_FPB:   begin t_FTx = w_Src_Byte; t_FLast = (r_Left == 24'd1) || (r_Dst[7:0] == 8'hFF); end
            S_WREN:  begin t_FTx = 8'h06; t_FLast = 1'b1; end
            S_POLLC: t_FTx = 8'h05;
            S_POLLR: t_FLast = 1'b1;
            default: ;
        endcase
    end
    wire w_FGo  = w_FByte && !r_Wait && !i_F_Busy && i_F_Gnt;
    wire w_FEnd = w_FByte && r_Wait && i_F_Done;

    /* ---------- bus requests ---------- */
    wire w_Bus = (r_State == S_RD) || (r_State == S_WR) || (r_State == S_SW) ||
                 (r_State == S_SRD) || (r_State == S_WRB) || (r_State == S_ZERO);
    reg [31:0] t_BAddr, t_BWdata;
    reg        t_BWrite;
    reg [3:0]  t_BBE;
    always @(*) begin
        t_BAddr  = 32'h0;
        t_BWdata = 32'h0;
        t_BWrite = 1'b0;
        t_BBE    = 4'hF;
        case (r_State)
            S_RD:   t_BAddr = {r_Src[31:2], 2'b00};
            S_WR:   begin t_BAddr = r_Dst; t_BWrite = 1'b1; t_BWdata = r_Word; end
            S_ZERO: begin t_BAddr = r_Dst; t_BWrite = 1'b1; end
            S_SW:   begin t_BAddr = P_SPI_ADDR; t_BWrite = 1'b1; t_BBE = 4'b0001;
                          t_BWdata = {24'h0, (r_Mode == M_MSPI) ? w_Src_Byte :
                                             r_Hdr              ? r_Cmd      : r_Fill}; end
            S_SRD:  t_BAddr = P_SPI_ADDR;
            S_WRB:  begin t_BAddr = {r_Dst[31:2], 2'b00}; t_BWrite = 1'b1; t_BBE = w_Dst_BE;
                          t_BWdata = {r_Word[7:0], r_Word[7:0], r_Word[7:0], r_Word[7:0]}; end
            default: ;
        endcase
    end

    /* ---------- the own register window is never a bus target ---------- */
    wire w_Deny = w_Bus && ((t_BAddr & ~32'hFFF) == P_DMA_BASE);

    /* ---------- CRC, one byte per event ---------- */
    reg [7:0] t_Crc_Byte;
    reg       t_Crc_Upd;
    always @(*) begin
        t_Crc_Byte = i_F_Rx;
        t_Crc_Upd  = 1'b0;
        if (r_State == S_FDAT && w_FEnd)
            t_Crc_Upd = r_Crc_En;
        if (r_State == S_FPB && w_FEnd) begin
            t_Crc_Byte = w_Src_Byte;
            t_Crc_Upd  = r_Crc_En;
        end
        if (r_State == S_SWAIT && !i_Spi_Busy && r_Mode == M_MSPI) begin
            t_Crc_Byte = w_Src_Byte;
            t_Crc_Upd  = r_Crc_En;
        end
        if (r_State == S_SRD && i_Bus_Done && !i_Bus_Err) begin
            t_Crc_Byte = i_Bus_Rdata[7:0];
            t_Crc_Upd  = r_Crc_En;
        end
    end
    wire [15:0] w_Crc_Next;
    RV_CRC16_BYTE u_crc (.i_Crc(r_Crc), .i_Byte(t_Crc_Byte), .o_Crc(w_Crc_Next));

    /* ---------- start checks ---------- */
    wire w_Mode_Ok = (r_Mode == M_COPY) || (r_Mode == M_FRD) || (r_Mode == M_FPG) ||
                     (r_Mode == M_ERASE) || (r_Mode == M_MSPI) || (r_Mode == M_SPIM) ||
                     (r_Mode == M_ZERO);
    wire w_Bad = !w_Mode_Ok || (r_Len == 24'd0) ||
                 ((r_Mode == M_COPY) && ((r_Src[1:0] != 2'd0) || (r_Dst[1:0] != 2'd0) || (r_Len[1:0] != 2'd0))) ||
                 ((r_Mode == M_FRD)  && ((r_Dst[1:0] != 2'd0) || (r_Len[1:0] != 2'd0))) ||
                 ((r_Mode == M_ZERO) && ((r_Dst[1:0] != 2'd0) || (r_Len[1:0] != 2'd0))) ||
                 (r_Burst && ((r_Mode != M_SPIM) || (r_Cnt == 16'd0)));
    wire w_Flash_Mode = (r_Mode == M_FRD) || (r_Mode == M_FPG) || (r_Mode == M_ERASE);
    wire w_Spi_Mode   = (r_Mode == M_MSPI) || (r_Mode == M_SPIM);

    wire w_Start = i_Reg_Write && (i_Reg_Idx == 3'd3) && i_Reg_Wdata[31] && !w_Busy;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Src <= 32'h0; r_Dst <= 32'h0; r_Word <= 32'h0;
            r_Len <= 24'h0; r_Left <= 24'h0;
            r_Mode <= 4'h0; r_Code <= 4'h0; r_Set_Code <= 4'h0;
            r_Crc_En <= 1'b0; r_Ie <= 1'b0; r_Done <= 1'b0; r_Err <= 1'b0;
            r_Wait <= 1'b0; r_FReq <= 1'b0; r_SReq <= 1'b0;
            r_Fill <= 8'hFF; r_Crc <= 16'hFFFF;
            r_State <= S_IDLE; r_B <= 2'd0; r_Cmd_N <= 3'd0;
            r_Trg <= 1'b0; r_Burst <= 1'b0; r_Cmd <= 8'h0; r_Cnt <= 16'h0;
            r_CS <= 1'b0; r_Hdr <= 1'b0; r_Trig_D <= 1'b0; r_Trig_P <= 1'b0;
        end
        else begin
            /* register writes */
            if (i_Reg_Write && !w_Busy) begin
                case (i_Reg_Idx)
                    3'd0: r_Src <= i_Reg_Wdata;
                    3'd1: r_Dst <= i_Reg_Wdata;
                    3'd2: r_Len <= i_Reg_Wdata[23:0];
                    3'd3: begin
                        r_Mode   <= i_Reg_Wdata[3:0];
                        r_Crc_En <= i_Reg_Wdata[4];
                        r_Ie     <= i_Reg_Wdata[5];
                        r_Trg    <= i_Reg_Wdata[6];
                        r_Burst  <= i_Reg_Wdata[7];
                        r_Fill   <= i_Reg_Wdata[15:8];
                        r_Cmd    <= i_Reg_Wdata[23:16];
                    end
                    3'd5: r_Crc <= i_Reg_Wdata[15:0];
                    3'd7: r_Cnt <= i_Reg_Wdata[15:0];
                    default: ;
                endcase
            end
            if (i_Reg_Write && (i_Reg_Idx == 3'd4)) begin
                if (i_Reg_Wdata[1]) r_Done <= 1'b0;
                if (i_Reg_Wdata[2]) r_Err  <= 1'b0;
            end
            if (w_Start) begin
                r_State <= S_START;
                r_Done  <= 1'b0;
                r_Err   <= 1'b0;
                r_Code  <= 4'd0;
            end

            /* watch the burst trigger, latch rising edges. A start clears
               the latch, so only edges from the start on count. */
            r_Trig_D <= i_Trig_S;
            if (w_Start)               r_Trig_P <= 1'b0;
            if (i_Trig_S && !r_Trig_D) r_Trig_P <= 1'b1;

            if (w_FGo)  r_Wait <= 1'b1;
            if (w_FEnd) r_Wait <= 1'b0;
            if (t_Crc_Upd) r_Crc <= w_Crc_Next;

            /* a rejected address or a bus error ends any transfer */
            if (w_Deny) begin
                r_Set_Code <= 4'd13;
                r_State    <= S_ERR;
            end
            else if (w_Bus && i_Bus_Err) begin
                r_Set_Code <= 4'd5;
                r_State    <= S_ERR;
            end
            else case (r_State)
                S_IDLE: ;
                S_START: begin
                    r_Left <= r_Len;
                    r_B    <= 2'd0;
                    if (w_Bad) begin
                        r_Set_Code <= 4'd4;
                        r_State    <= S_ERR;
                    end
                    else if (w_Flash_Mode) begin
                        r_FReq  <= 1'b1;
                        r_State <= S_FREQ;
                    end
                    else if (r_Mode == M_ZERO)
                        r_State <= S_ZERO;
                    else if (w_Spi_Mode) begin
                        r_SReq  <= 1'b1;
                        r_State <= S_SREQ;
                    end
                    else
                        r_State <= S_RD;
                end
                S_FREQ: if (i_F_Gnt && !i_F_Busy) begin
                    if (w_Rd_Mode) begin
                        r_Cmd_N <= 3'd4;
                        r_State <= S_FCMD;
                    end
                    else
                        r_State <= S_WREN;
                end
                S_WREN: if (w_FEnd) begin
                    r_Cmd_N <= 3'd4;
                    r_State <= S_FCMD;
                end
                S_FCMD: if (w_FEnd) begin
                    r_Cmd_N <= r_Cmd_N - 3'd1;
                    if (r_Cmd_N == 3'd1) begin
                        if (r_Mode == M_FPG)
                            r_State <= S_RD;
                        else if (r_Mode == M_ERASE) begin
                            r_Dst   <= r_Dst + 32'd4096;
                            r_Left  <= r_Left - 24'd1;
                            r_State <= S_POLLC;
                        end
                        else
                            r_State <= S_FDAT;
                    end
                end
                S_FDAT: if (w_FEnd) begin                       /* flash read, a word every 4 bytes */
                    r_Word <= w_New_Word;
                    r_B    <= r_B + 2'd1;
                    r_Left <= r_Left - 24'd1;
                    if (r_B == 2'd3) r_State <= S_WR;
                end
                S_WR: if (i_Bus_Done) begin
                    r_Dst <= r_Dst + 32'd4;
                    if (r_Mode == M_COPY) begin
                        r_Left  <= r_Left - 24'd4;
                        r_State <= (r_Left == 24'd4) ? S_FIN : S_RD;
                    end
                    else
                        r_State <= (r_Left == 24'd0) ? S_FIN : S_FDAT;
                end
                S_RD: if (i_Bus_Done) begin
                    r_Word <= i_Bus_Rdata;
                    if (r_Mode == M_COPY) begin
                        r_Src   <= r_Src + 32'd4;
                        r_State <= S_WR;
                    end
                    else if (r_Mode == M_FPG)
                        r_State <= S_FPB;
                    else
                        r_State <= S_SW;
                end
                S_FPB: if (w_FEnd) begin                        /* a program byte, a new command at a page edge */
                    r_Src   <= r_Src + 32'd1;
                    r_Dst   <= r_Dst + 32'd1;
                    r_Left  <= r_Left - 24'd1;
                    r_State <= t_FLast ? S_POLLC : S_RD;
                end
                S_ZERO: if (i_Bus_Done) begin
                    r_Dst  <= r_Dst + 32'd4;
                    r_Left <= r_Left - 24'd4;
                    if (r_Left == 24'd4) r_State <= S_FIN;
                end
                S_POLLC: if (w_FEnd) r_State <= S_POLLR;
                S_POLLR: if (w_FEnd) begin
                    if (i_F_Rx[0])              r_State <= S_POLLC;   /* WIP, ask again */
                    else if (r_Left == 24'd0)   r_State <= S_FIN;
                    else                        r_State <= S_WREN;
                end
                S_SREQ: if (i_S_Gnt) r_State <= (r_Mode == M_MSPI) ? S_RD :
                                                r_Burst            ? S_TRIG : S_SW;
                S_TRIG: if (!r_Trg || r_Trig_P) begin           /* a burst begins */
                    r_Trig_P <= 1'b0;
                    r_CS     <= 1'b1;
                    r_Hdr    <= 1'b1;
                    r_State  <= S_SW;
                end
                S_SW:   if (i_Bus_Done) r_State <= S_SW1;
                S_SW1:  r_State <= S_SWAIT;                     /* RV_SPI raises BUSY */
                S_SWAIT: if (!i_Spi_Busy) begin
                    if (r_Mode == M_MSPI) begin
                        r_Src   <= r_Src + 32'd1;
                        r_Left  <= r_Left - 24'd1;
                        r_State <= (r_Left == 24'd1) ? S_FIN : S_RD;
                    end
                    else if (r_Hdr) begin                       /* the command's answer is dropped */
                        r_Hdr   <= 1'b0;
                        r_State <= S_SW;
                    end
                    else
                        r_State <= S_SRD;
                end
                S_SRD: if (i_Bus_Done) begin
                    r_Word[7:0] <= i_Bus_Rdata[7:0];
                    r_State     <= S_WRB;
                end
                S_WRB: if (i_Bus_Done) begin
                    r_Dst   <= r_Dst + 32'd1;
                    r_Left  <= r_Left - 24'd1;
                    if (r_Left != 24'd1)
                        r_State <= S_SW;
                    else if (!r_Burst)
                        r_State <= S_FIN;
                    else begin                                  /* a burst ends */
                        r_CS <= 1'b0;
                        if (r_Cnt == 16'd1) begin
                            r_Cnt   <= 16'd0;
                            r_State <= S_FIN;
                        end
                        else begin
                            r_Cnt   <= r_Cnt - 16'd1;
                            r_Left  <= r_Len;
                            r_State <= S_TRIG;
                        end
                    end
                end
                S_FIN: begin
                    r_FReq  <= 1'b0;
                    r_SReq  <= 1'b0;
                    r_CS    <= 1'b0;
                    r_Hdr   <= 1'b0;
                    r_Done  <= 1'b1;
                    r_State <= S_IDLE;
                end
                S_ERR: begin
                    r_FReq  <= 1'b0;
                    r_SReq  <= 1'b0;
                    r_CS    <= 1'b0;
                    r_Hdr   <= 1'b0;
                    r_Err   <= 1'b1;
                    r_Code  <= r_Set_Code;
                    r_State <= S_IDLE;
                end
                default: begin                                  /* no such state */
                    r_Set_Code <= 4'd4;
                    r_State    <= S_ERR;
                end
            endcase
        end
    end

    /* ---------- register reads ---------- */
    always @(*) begin
        case (i_Reg_Idx)
            3'd0: o_Reg_Rdata = r_Src;
            3'd1: o_Reg_Rdata = r_Dst;
            3'd2: o_Reg_Rdata = {8'h0, r_Len};
            3'd3: o_Reg_Rdata = {w_Busy, 7'h0, r_Cmd, r_Fill, r_Burst, r_Trg, r_Ie, r_Crc_En, r_Mode};
            3'd4: o_Reg_Rdata = {24'h0, r_Code, 1'b0, r_Err, r_Done, w_Busy};
            3'd5: o_Reg_Rdata = {16'h0, r_Crc};
            3'd6: o_Reg_Rdata = {8'h0, r_Left};
            3'd7: o_Reg_Rdata = {16'h0, r_Cnt};
            default: o_Reg_Rdata = 32'h0;
        endcase
    end

    assign o_Bus_Req   = w_Bus && !w_Deny;
    assign o_Bus_Want  = w_Bus;
    assign o_Bus_Addr  = t_BAddr;
    assign o_Bus_Write = t_BWrite;
    assign o_Bus_Wdata = t_BWdata;
    assign o_Bus_BE    = t_BBE;
    assign o_F_Req     = r_FReq;
    assign o_F_Go      = w_FGo;
    assign o_F_Tx      = t_FTx;
    assign o_F_Last    = t_FLast;
    assign o_F_Release = r_FReq && ((r_State == S_FIN) || (r_State == S_ERR));
    assign o_S_Req     = r_SReq;
    assign o_CS_Force  = r_CS;
    assign o_IRQ       = r_Ie && (r_Done || r_Err);
endmodule
