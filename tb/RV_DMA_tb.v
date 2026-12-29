// RV_DMA testbench, self-checking
// RV_DMA with the RV_SPI_FLASH model on the flash pins, a memory model on
// the bus master port (code 8 KB at 0, data 8 KB at 0x1_0000, SRAM reads
// take two clocks, a page write protect mask on the code) and an IO SPI
// model at 0x1000_3000 that stays busy a random time per byte. The bus
// grant is random, so every access also waits and restarts.
// Covers the idle state after reset, register read-back, each mode on
// both channels (COPY, FLASH_RD, FLASH_PG, ERASE, MEM_SPI, SPI_MEM, ZERO),
// SPI_MEM bursts (framed by CS force and a command byte, triggered and
// back to back, CNT counting down, the burst start checks),
// CRC on and off, the FILL byte, the flash program across page edges and
// the erase with no flash protocol mistakes, the CS high time between
// flash commands, both channels at once and in a queue for the flash,
// every mode number that does not exist (error 4, no bus or flash
// traffic), the other start checks, bus errors, write protected pages,
// the own register window (error 13), a reset in the middle of a flash
// read, and the IRQ.
// Last line: "PASS <n> checks" or "FAIL <e> of <n> checks".

module testbench();

reg         i_Clk = 1'b0, i_Rst = 1'b0;
reg         i_Sel = 1'b0, i_Write = 1'b0;
reg  [7:0]  i_Addr = 8'h0;
reg  [31:0] i_Wdata = 32'h0;
wire [31:0] o_Rdata;
wire        m_Req, m_Write, f_SCK, f_CS_N, f_MOSI, f_MISO, o_IRQ;
wire [31:0] m_Addr, m_Wdata;
wire [3:0]  m_BE;
reg         g_En = 1'b1;
reg  [31:0] wp = 32'h0;
reg         spi_busy = 1'b0;
reg         trig = 1'b0;
wire        w_CS_F;
integer     j;

always #5 i_Clk = ~i_Clk;

integer errors = 0, total = 0, k, t, txn = 0, spi_viol = 0;
integer bus_cnt = 0, cs_cnt = 0, win_hits = 0, b0, c0;
reg  [31:0] mem [0:4095];          /* code words 0 to 2047, data words 2048 to 4095 */
reg  [7:0]  txlog [0:1023];
reg  [7:0]  spi_data = 8'h0;
integer     spi_cnt = 0;
reg  [15:0] tcrc;
reg  [31:0] rv, keep;
reg  [7:0]  b;
reg  [3:0]  md;

/* ---------- bus model ---------- */
wire        a_Code = (m_Addr < 32'h2000);
wire        a_Data = (m_Addr >= 32'h1_0000) && (m_Addr < 32'h1_2000);
wire        a_Spi  = (m_Addr == 32'h1000_3000);
wire        a_Sram = a_Code | a_Data;
wire [11:0] a_Idx  = a_Code ? {1'b0, m_Addr[12:2]} : {1'b1, m_Addr[12:2]};
wire        w_Gnt  = m_Req & g_En;
reg         pend = 1'b0;
reg  [31:0] pend_a = 32'h0;
wire        w_Err  = !(a_Sram | a_Spi) | (a_Code & m_Write & wp[m_Addr[12:8]]);
wire        w_Rdy  = m_Write | !a_Sram | (pend && pend_a == m_Addr);
wire [31:0] w_Rd   = a_Spi ? {24'h0, spi_data} : mem[a_Idx];

always @(posedge i_Clk) begin
    if (m_Req) bus_cnt = bus_cnt + 1;
    if (m_Req && ((m_Addr & ~32'hFFF) == 32'h1000_4000)) win_hits = win_hits + 1;
    pend   <= w_Gnt & !m_Write & a_Sram & !(pend && pend_a == m_Addr);
    pend_a <= m_Addr;
    if (w_Gnt && w_Rdy && !w_Err && m_Write && a_Sram) begin
        if (m_BE[0]) mem[a_Idx][7:0]   <= m_Wdata[7:0];
        if (m_BE[1]) mem[a_Idx][15:8]  <= m_Wdata[15:8];
        if (m_BE[2]) mem[a_Idx][23:16] <= m_Wdata[23:16];
        if (m_BE[3]) mem[a_Idx][31:24] <= m_Wdata[31:24];
    end
    if (spi_cnt > 0) begin
        spi_cnt = spi_cnt - 1;
        if (spi_cnt == 0) spi_busy <= 1'b0;
    end
    if (w_Gnt && a_Spi) begin
        if (spi_busy) spi_viol = spi_viol + 1;
        if (m_Write) begin
            if (m_BE != 4'b0001) spi_viol = spi_viol + 1;
            txlog[txn] = m_Wdata[7:0];
            txn        = txn + 1;
            spi_data  <= 8'h30 + txn * 7;
            spi_busy  <= 1'b1;
            spi_cnt    = 2 + {$random} % 11;
        end
    end
end
always @(negedge i_Clk) g_En = ({$random} % 4) != 0;

/* CS must stay high at least DIV + 2 clocks between flash commands */
time cs_up = 0;
integer cs_short = 0;
always @(posedge f_CS_N) cs_up = $time;
always @(negedge f_CS_N) begin
    cs_cnt = cs_cnt + 1;
    if (cs_up != 0 && $time - cs_up < 30) cs_short = cs_short + 1;
end

RV_DMA #(.P_DIV(16'd1)) dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst),
    .i_Sel(i_Sel), .i_Addr(i_Addr), .i_Wdata(i_Wdata), .i_Write(i_Write), .o_Rdata(o_Rdata),
    .o_M_Req(m_Req), .o_M_Addr(m_Addr), .o_M_Write(m_Write), .o_M_Wdata(m_Wdata), .o_M_BE(m_BE),
    .i_M_Gnt(w_Gnt), .i_M_Ready(w_Rdy), .i_M_Err(w_Err), .i_M_Rdata(w_Rd),
    .i_Flash_MISO(f_MISO), .o_Flash_SCK(f_SCK), .o_Flash_CS_N(f_CS_N), .o_Flash_MOSI(f_MOSI),
    .i_Spi_Busy(spi_busy), .i_Trig(trig), .o_CS_Force(w_CS_F), .o_IRQ(o_IRQ)
);

RV_SPI_FLASH #(.P_BYTES(65536)) fl (.i_SCK(f_SCK), .i_CS_N(f_CS_N), .i_MOSI(f_MOSI), .o_MISO(f_MISO));

/* ---------- tasks ---------- */
task chk(input ok, input [8*40-1:0] what);
    begin
        total = total + 1;
        if (!ok) begin
            errors = errors + 1;
            if (errors <= 25) $display("ERROR %0s at %0t", what, $time);
        end
    end
endtask

task wr(input [7:0] a, input [31:0] d);
    begin
        @(negedge i_Clk); i_Sel = 1; i_Write = 1; i_Addr = a; i_Wdata = d;
        @(negedge i_Clk); i_Sel = 0; i_Write = 0;
    end
endtask

task rd(input [7:0] a);
    begin
        @(negedge i_Clk); i_Sel = 1; i_Addr = a; #1 rv = o_Rdata;
        @(negedge i_Clk); i_Sel = 0;
    end
endtask

task crc_b(input [7:0] x);
    integer j;
    begin
        for (j = 7; j >= 0; j = j - 1)
            tcrc = {tcrc[14:0], 1'b0} ^ ((tcrc[15] ^ x[j]) ? 16'h1021 : 16'h0);
    end
endtask

task wait_ch(input integer ch);
    begin
        rv = 1; t = 0;
        while (rv[0] && t < 400000) begin rd(ch * 32 + 16); t = t + 1; end
        chk(t < 400000, "channel finished");
    end
endtask

/* start a channel and wait for it to end, rv holds STATUS */
task run(input integer ch, input [31:0] src, input [31:0] dst, input [31:0] len, input [31:0] ctrl);
    begin
        wr(ch * 32 + 0, src); wr(ch * 32 + 4, dst); wr(ch * 32 + 8, len); wr(ch * 32 + 20, 32'hFFFF);
        wr(ch * 32 + 12, ctrl | 32'h8000_0000);
        wait_ch(ch);
    end
endtask

task reset_dut;
    begin
        @(negedge i_Clk); i_Rst = 1;
        repeat (3) @(posedge i_Clk);
        #1 i_Rst = 0;
    end
endtask

task pulse_trig;
    begin
        @(negedge i_Clk); trig = 1;
        repeat (4) @(posedge i_Clk);
        @(negedge i_Clk); trig = 0;
    end
endtask

/* everything idle, as after reset */
task idle_chk;
    begin
        #1;
        chk(f_CS_N === 1'b1 && f_SCK === 1'b0, "flash pins idle");
        chk(m_Req === 1'b0 && o_IRQ === 1'b0, "no bus request, no IRQ");
        rd(16); chk(rv == 32'h0, "ch0 STATUS idle");
        rd(48); chk(rv == 32'h0, "ch1 STATUS idle");
    end
endtask

/* ---------- tests ---------- */
initial begin
    for (k = 0; k < 4096; k = k + 1) mem[k] = $random;

    /* 1. after reset */
    #2 i_Rst = 1'b1;          /* power up, reset rises */
    #1 chk(f_CS_N === 1'b1 && f_SCK === 1'b0, "flash pins idle in reset");
    reset_dut;
    idle_chk;
    for (k = 0; k < 2; k = k + 1) begin
        rd(k * 32 + 0);  chk(rv == 32'h0, "SRC reset");
        rd(k * 32 + 4);  chk(rv == 32'h0, "DST reset");
        rd(k * 32 + 8);  chk(rv == 32'h0, "LEN reset");
        rd(k * 32 + 12); chk(rv == 32'h0000_FF00, "CTRL reset, FILL 0xFF");
        rd(k * 32 + 20); chk(rv == 32'h0000_FFFF, "CRC reset");
        rd(k * 32 + 24); chk(rv == 32'h0, "LEFT reset");
    end

    /* 2. register read-back */
    for (k = 0; k < 2; k = k + 1) begin
        wr(k * 32 + 0, 32'hA5A5_0003 + k);   rd(k * 32 + 0);  chk(rv == 32'hA5A5_0003 + k, "SRC read-back");
        wr(k * 32 + 4, 32'h5A5A_1001 + k);   rd(k * 32 + 4);  chk(rv == 32'h5A5A_1001 + k, "DST read-back");
        wr(k * 32 + 8, 32'hFF12_3456);       rd(k * 32 + 8);  chk(rv == 32'h0012_3456, "LEN read-back, 24 bits");
        wr(k * 32 + 12, 32'h7FFF_FF7F);      rd(k * 32 + 12); chk(rv == 32'h00FF_FF7F, "CTRL read-back, 24 bits");
        wr(k * 32 + 12, 32'h0000_3C25);      rd(k * 32 + 12); chk(rv == 32'h0000_3C25, "CTRL read-back 2");
        wr(k * 32 + 20, 32'hFFFF_1234);      rd(k * 32 + 20); chk(rv == 32'h0000_1234, "CRC read-back, 16 bits");
        wr(k * 32 + 24, 32'h0000_0077);      rd(k * 32 + 24); chk(rv == 32'h0, "LEFT read only");
        wr(k * 32 + 16, 32'hFFFF_FFFF);      rd(k * 32 + 16); chk(rv == 32'h0, "STATUS still idle");
        wr(k * 32 + 28, 32'h1234_5678);      rd(k * 32 + 28); chk(rv == 32'h0000_5678, "CNT read-back, 16 bits");
        wr(k * 32 + 28, 32'h0);
    end
    rd(8'h00); chk(rv == 32'hA5A5_0003, "ch1 writes leave ch0 alone");
    for (k = 8'h40; k < 256; k = k + 4) begin
        wr(k, 32'hFFFF_FFFF); rd(k); chk(rv == 32'h0, "offset past the window reads 0");
    end
    rd(8'h0C); chk(rv == 32'h0000_3C25, "high writes changed nothing");
    chk(m_Req == 1'b0 && f_CS_N == 1'b1 && bus_cnt == 0 && cs_cnt == 0, "register writes move nothing");

    /* 3. COPY on both channels, data to data and code to data */
    run(0, 32'h1_0000, 32'h1_1000, 32'd256, 32'h1);
    chk(rv == 32'h2, "copy done");
    for (k = 0; k < 64; k = k + 1) chk(mem[2048 + 1024 + k] == mem[2048 + k], "copy word");
    rd(0); chk(rv == 32'h1_0100, "SRC moved");
    rd(4); chk(rv == 32'h1_1100, "DST moved");
    rd(24); chk(rv == 32'h0, "LEFT 0 after copy");
    rd(8); chk(rv == 32'd256, "LEN kept");
    keep = mem[2048 + 1537];
    run(1, 32'h0000_0100, 32'h1_1800, 32'd4, 32'h1);
    chk(rv == 32'h2, "copy ch1 done");
    chk(mem[2048 + 1536] == mem[64] && mem[2048 + 1537] == keep, "copy one word");

    /* 4. FLASH_RD with CRC on, then with CRC off */
    for (k = 0; k < 2048; k = k + 1) fl.r_Mem[16'h4000 + k] = $random;
    run(1, 32'h4003, 32'h1_0200, 32'd400, 32'h12);
    chk(rv == 32'h2, "flash read done");
    tcrc = 16'hFFFF;
    for (k = 0; k < 400; k = k + 1) begin
        crc_b(fl.r_Mem[16'h4003 + k]);
        chk(mem[2048 + 128 + k / 4][8 * (k % 4) +: 8] == fl.r_Mem[16'h4003 + k], "flash read byte");
    end
    rd(32 + 20); chk(rv[15:0] == tcrc, "flash read CRC");
    rd(32 + 24); chk(rv == 0, "LEFT 0");
    rd(32 + 4);  chk(rv == 32'h1_0200 + 400, "DST moved");
    run(0, 32'h4100, 32'h1_0800, 32'd64, 32'h02);
    chk(rv == 32'h2, "flash read ch0 done");
    for (k = 0; k < 64; k = k + 1) chk(mem[2048 + 512 + k / 4][8 * (k % 4) +: 8] == fl.r_Mem[16'h4100 + k], "flash read ch0 byte");
    rd(20); chk(rv == 32'hFFFF, "CRC off leaves CRC");
    #1 chk(f_CS_N, "CS high after flash read");

    /* 5. FLASH_PG across page edges, then read back */
    for (k = 0; k < 2048; k = k + 1) mem[k] = $random;
    run(0, 32'h0000_0101, 32'h0000_92F0, 32'd600, 32'h14);
    chk(rv == 32'h2, "program done");
    tcrc = 16'hFFFF;
    for (k = 0; k < 600; k = k + 1) begin
        b = mem[(16'h101 + k) / 4][8 * ((16'h101 + k) % 4) +: 8];
        crc_b(b);
        chk(fl.r_Mem[16'h92F0 + k] == b, "programmed byte");
    end
    rd(20); chk(rv[15:0] == tcrc, "program CRC");
    chk(fl.r_Mem[16'h92EF] == 8'hFF && fl.r_Mem[16'h92F0 + 600] == 8'hFF, "program edges");
    chk(fl.r_Viol == 0, "no flash mistakes in program");
    run(1, 32'h0000_0010, 32'h0000_9800, 32'd5, 32'h4);
    chk(rv == 32'h2, "program ch1 done");
    for (k = 0; k < 5; k = k + 1) chk(fl.r_Mem[16'h9800 + k] == mem[4 + k / 4][8 * (k % 4) +: 8], "programmed byte ch1");

    /* 6. ERASE 2 sectors, then 1 on channel 0 */
    for (k = 16'hA000 - 4; k < 16'hD000 + 4; k = k + 1) fl.r_Mem[k] = 8'h5A;
    run(1, 32'h0, 32'h0000_A123, 32'd2, 32'h5);
    chk(rv == 32'h2, "erase done");
    chk(fl.r_Mem[16'hA000] == 8'hFF && fl.r_Mem[16'hBFFF] == 8'hFF && fl.r_Mem[16'hA800] == 8'hFF, "erased");
    chk(fl.r_Mem[16'h9FFF] == 8'h5A && fl.r_Mem[16'hC000] == 8'h5A, "neighbours kept");
    rd(32 + 4); chk(rv == 32'h0000_C123, "DST moved a sector each");
    run(0, 32'h0, 32'h0000_CFFF, 32'd1, 32'h5);
    chk(rv == 32'h2, "erase ch0 done");
    chk(fl.r_Mem[16'hC000] == 8'hFF && fl.r_Mem[16'hCFFF] == 8'hFF && fl.r_Mem[16'hD000] == 8'h5A, "erased ch0");
    chk(fl.r_Viol == 0, "no flash mistakes in erase");
    chk(cs_short == 0, "CS high time between commands");

    /* 7. MEM_SPI from an odd address with CRC */
    txn = 0;
    run(0, 32'h1_0003, 32'h0, 32'd37, 32'h16);
    chk(rv == 32'h2 && txn == 37, "SPI out count");
    tcrc = 16'hFFFF;
    for (k = 0; k < 37; k = k + 1) begin
        b = mem[2048 + (3 + k) / 4][8 * ((3 + k) % 4) +: 8];
        crc_b(b); chk(txlog[k] == b, "SPI out byte");
    end
    rd(20); chk(rv[15:0] == tcrc, "SPI out CRC");

    /* 8. SPI_MEM to an odd address with the fill byte, both channels */
    txn = 0; mem[2048 + 512] = 32'h1122_3344; mem[2048 + 516] = 32'h5566_7788;
    run(1, 32'h0, 32'h1_0801, 32'd18, 32'hA517);
    chk(rv == 32'h2 && txn == 18, "SPI in count");
    tcrc = 16'hFFFF;
    for (k = 0; k < 18; k = k + 1) begin
        b = 8'h30 + (k + 1) * 7; crc_b(b);
        chk(txlog[k] == 8'hA5, "fill byte A5");
        chk(mem[2048 + 512 + (1 + k) / 4][8 * ((1 + k) % 4) +: 8] == b, "SPI in byte");
    end
    chk(mem[2048 + 512][7:0] == 8'h44 && mem[2048 + 516][31:24] == 8'h55, "SPI in edges kept");
    rd(52); chk(rv[15:0] == tcrc, "SPI in CRC");
    txn = 0;
    run(0, 32'h0, 32'h1_0900, 32'd3, 32'h3C07);
    chk(rv == 32'h2 && txn == 3, "SPI in ch0 count");
    for (k = 0; k < 3; k = k + 1) chk(txlog[k] == 8'h3C, "fill byte 3C");
    chk(spi_viol == 0, "SPI never used while busy");

    /* 8b. SPI_MEM bursts: framed by CS, a command byte first, triggered */
    txn = 0;
    wr(28, 32'd3);                        /* CNT, 3 bursts */
    wr(0, 32'h0); wr(4, 32'h1_0C00); wr(8, 32'd5); wr(20, 32'hFFFF);
    wr(12, 32'h80AB_FFF7);                /* start: BURST TRG IRQ CRC, CMD AB, FILL FF, SPI_MEM */
    repeat (40) @(posedge i_Clk);
    rd(16); chk(rv[0], "burst armed, busy");
    chk(txn == 0 && w_CS_F === 1'b0, "armed: no SPI traffic, CS free");
    for (t = 0; t < 3; t = t + 1) begin
        pulse_trig;
        wait (w_CS_F === 1'b1);
        wait (w_CS_F === 1'b0);
        rd(28); chk(rv == 2 - t, "bursts left counts down");
    end
    wait_ch(0); chk(rv == 32'h2, "burst transfer done");
    #1 chk(o_IRQ, "IRQ on burst done");
    wr(16, 32'h2); #1 chk(!o_IRQ, "burst IRQ cleared");
    chk(txn == 18, "burst bytes, 3 of (1 + 5)");
    tcrc = 16'hFFFF; j = 0;
    for (k = 0; k < 18; k = k + 1) begin
        if (k % 6 == 0) chk(txlog[k] == 8'hAB, "the command byte leads each burst");
        else begin
            chk(txlog[k] == 8'hFF, "burst fill byte");
            b = 8'h30 + (k + 1) * 7; crc_b(b);
            chk(mem[2048 + 768 + j / 4][8 * (j % 4) +: 8] == b, "burst stored byte");
            j = j + 1;
        end
    end
    rd(20); chk(rv[15:0] == tcrc, "burst CRC skips the command answers");
    rd(4);  chk(rv == 32'h1_0C00 + 15, "DST moved across bursts");
    rd(28); chk(rv == 32'h0, "CNT 0 when done");

    /* 8c. untriggered bursts run back to back, channel 1 */
    txn = 0;
    wr(60, 32'd2);                        /* ch1 CNT */
    wr(32, 32'h0); wr(36, 32'h1_0D01); wr(40, 32'd3); wr(52, 32'hFFFF);
    wr(44, 32'h809C_5597);                /* start: BURST CRC, CMD 9C, FILL 55, SPI_MEM */
    wait_ch(1); chk(rv == 32'h2 && txn == 8, "untriggered bursts done, 2 of (1 + 3)");
    chk(txlog[0] == 8'h9C && txlog[4] == 8'h9C && txlog[1] == 8'h55, "untriggered frames");
    for (k = 0; k < 6; k = k + 1)
        chk(mem[2048 + 832 + (1 + k) / 4][8 * ((1 + k) % 4) +: 8] == ((8'h30 + (k + k / 3 + 2) * 7) & 8'hFF),
            "untriggered stored byte");
    chk(w_CS_F === 1'b0, "CS free after bursts");

    /* 8d. burst start checks: not SPI_MEM, or CNT 0, is error 4 */
    b0 = txn;
    wr(28, 32'd2);
    run(0, 32'h1_0000, 32'h0, 32'd4, 32'h86);  chk(rv[2] && rv[7:4] == 4, "burst with MEM_SPI");
    wr(28, 32'd0);
    run(0, 32'h0, 32'h1_0100, 32'd4, 32'h87);  chk(rv[2] && rv[7:4] == 4, "burst with CNT 0");
    chk(txn == b0, "rejected bursts move nothing");

    /* 9. ZERO on both channels */
    mem[2048 + 63] = 32'h1; mem[2048 + 64] = 32'h2; mem[2048 + 66] = 32'h3; mem[2048 + 67] = 32'h4;
    run(0, 0, 32'h1_0100, 12, 32'h9);    chk(rv == 32'h2, "zero done");
    chk(mem[2048 + 63] == 32'h1 && mem[2048 + 64] == 0 && mem[2048 + 65] == 0 && mem[2048 + 66] == 0 &&
        mem[2048 + 67] == 32'h4, "zero LEN bytes and no more");
    mem[2048 + 99] = 32'h9; mem[2048 + 100] = 32'h7; mem[2048 + 101] = 32'h8;
    run(1, 0, 32'h1_0190, 4, 32'h9);     chk(rv == 32'h2, "zero ch1 done");
    chk(mem[2048 + 99] == 32'h9 && mem[2048 + 100] == 0 && mem[2048 + 101] == 32'h8, "zero ch1 one word");
    run(0, 0, 32'h1_0102, 8, 32'h9);     chk(rv[2] && rv[7:4] == 4, "zero misaligned");
    run(1, 0, 32'h1_0100, 6, 32'h9);     chk(rv[2] && rv[7:4] == 4, "zero length");

    /* 10. both channels at once, flash read and SPI out, then a flash queue */
    txn = 0;
    wr(0, 32'h4000); wr(4, 32'h1_1000); wr(8, 32'd512); wr(12, 32'h8000_0002);
    wr(32, 32'h1_0000); wr(36, 32'h0); wr(40, 32'd64); wr(44, 32'h8000_0006);
    wait_ch(0); chk(rv == 32'h2, "both ch0");
    wait_ch(1); chk(rv == 32'h2 && txn == 64, "both ch1");
    for (k = 0; k < 512; k = k + 1) chk(mem[2048 + 1024 + k / 4][8 * (k % 4) +: 8] == fl.r_Mem[16'h4000 + k], "both flash byte");
    for (k = 0; k < 64; k = k + 1) chk(txlog[k] == mem[2048 + k / 4][8 * (k % 4) +: 8], "both SPI byte");
    wr(0, 32'h4100); wr(4, 32'h1_1400); wr(8, 32'd256); wr(12, 32'h8000_0002);
    wr(32, 32'h4200); wr(36, 32'h1_1600); wr(40, 32'd256); wr(44, 32'h8000_0002);
    wait_ch(0); wait_ch(1);
    for (k = 0; k < 256; k = k + 1) begin
        chk(mem[2048 + 1280 + k / 4][8 * (k % 4) +: 8] == fl.r_Mem[16'h4100 + k], "queue ch0 byte");
        chk(mem[2048 + 1408 + k / 4][8 * (k % 4) +: 8] == fl.r_Mem[16'h4200 + k], "queue ch1 byte");
    end

    /* 11. mode numbers that do not exist: error 4, no bus or flash traffic */
    for (k = 0; k < 2; k = k + 1) begin
        for (md = 0; md < 15; md = md + 1) begin
            if (md == 0 || md == 3 || md == 8 || md >= 10) begin
                b0 = bus_cnt; c0 = cs_cnt;
                run(k, 32'h4000, 32'h1_0100, 32'd16, {16'h0, 8'h55, 4'h3, md});
                chk(rv == 32'h0000_0044, "unknown mode error 4");
                chk(bus_cnt == b0 && cs_cnt == c0, "unknown mode moves nothing");
            end
        end
        b0 = bus_cnt; c0 = cs_cnt;
        run(k, 32'h4000, 32'h1_0100, 32'd16, 32'hF);
        chk(rv == 32'h0000_0044 && bus_cnt == b0 && cs_cnt == c0, "mode 15 error 4");
        rd(k * 32 + 24); chk(rv == 32'd16, "LEFT is LEN after a rejected start");
    end

    /* 12. other start checks, bus errors, write protect, own window */
    b0 = bus_cnt; c0 = cs_cnt;
    run(0, 32'h1_0000, 32'h1_0100, 0, 32'h1); chk(rv[2] && rv[7:4] == 4, "length 0");
    run(0, 32'h1_0002, 32'h1_0100, 8, 32'h1); chk(rv[2] && rv[7:4] == 4, "copy misaligned");
    run(1, 32'h0, 32'h1_0101, 8, 32'h2);  chk(rv[2] && rv[7:4] == 4, "flash read misaligned");
    run(1, 32'h0, 32'h1_0100, 6, 32'h2);  chk(rv[2] && rv[7:4] == 4, "flash read length");
    run(1, 32'h0, 32'h0, 0, 32'h5);       chk(rv[2] && rv[7:4] == 4, "erase 0 sectors");
    chk(bus_cnt == b0 && cs_cnt == c0, "rejected starts move nothing");
    run(0, 32'h2000_0000, 32'h1_0100, 8, 32'h1); chk(rv == 32'h54, "bus error read");
    run(0, 32'h1_0000, 32'h0300_0000, 8, 32'h1); chk(rv == 32'h54, "bus error write");
    run(1, 32'h4000, 32'h0300_0000, 8, 32'h2);  chk(rv == 32'h54, "bus error in flash read");
    #1 chk(f_CS_N, "CS high after a flash read error");
    wp = 32'h0000_0004; mem[128] = 32'h0BAD_C0DE;
    run(0, 32'h1_0000, 32'h0000_0200, 8, 32'h1); chk(rv == 32'h54, "protected page");
    chk(mem[128] == 32'h0BAD_C0DE, "protected page not written");
    run(0, 32'h1_0000, 32'h0000_0300, 8, 32'h1); chk(rv == 32'h2, "page after is open");
    chk(mem[192] == mem[2048] && mem[193] == mem[2049], "open page written");
    wp = 32'h0;
    run(0, 32'h1000_4000, 32'h1_0100, 8, 32'h1); chk(rv == 32'hD4, "read own window error 13");
    run(1, 32'h1_0000, 32'h1000_4010, 8, 32'h1); chk(rv == 32'hD4, "write own window error 13");
    run(0, 32'h0, 32'h1000_4FFC, 4, 32'h9);      chk(rv == 32'hD4, "zero own window error 13");
    chk(win_hits == 0, "own window never on the bus");

    /* 13. register rules and IRQ */
    wr(16, 32'h6); rd(16); chk(rv[2:0] == 0, "STATUS clear, code kept");
    wr(0, 32'h1_0000); wr(4, 32'h1_1000); wr(8, 32'd1024); wr(12, 32'h8000_0021);
    wr(0, 32'h1234); wr(8, 32'd4); wr(12, 32'h8000_0005); wr(20, 32'h0);
    rd(0);  chk(rv != 32'h1234, "SRC write ignored while busy");
    rd(8);  chk(rv == 32'd1024, "LEN write ignored while busy");
    rd(20); chk(rv == 32'hFFFF, "CRC write ignored while busy");
    rd(12); chk(rv[31] && rv[3:0] == 1 && rv[5], "CTRL reads busy and mode");
    rd(16); chk(rv[0] && !rv[1], "STATUS busy");
    chk(!o_IRQ, "no IRQ while busy");
    wait_ch(0); chk(rv == 32'h2, "long copy done");
    #1 chk(o_IRQ, "IRQ on done");
    wr(16, 32'h4); #1 chk(o_IRQ, "IRQ stays, DONE not cleared");
    wr(16, 32'h2); #1 chk(!o_IRQ, "IRQ cleared");
    run(1, 0, 0, 4, 32'h20); #1 chk(o_IRQ, "IRQ on error");
    wr(48, 32'h4); #1 chk(!o_IRQ, "error cleared");
    run(1, 32'h1_0000, 32'h1_1000, 4, 32'h1); #1 chk(!o_IRQ, "no IRQ with IRQ off");
    run(0, 32'h1_0000, 32'h1_1000, 4, 32'h21); #1 chk(o_IRQ, "IRQ on ch0 done");
    wr(12, 32'h8000_0021); #1 chk(!o_IRQ, "a start clears DONE and IRQ");
    wait_ch(0); #1 chk(o_IRQ, "IRQ again");
    wr(16, 32'h2);

    /* 14. reset in the middle of a flash read */
    wr(0, 32'h4000); wr(4, 32'h1_1000); wr(8, 32'd1024); wr(12, 32'h8000_0012);
    repeat (300) @(posedge i_Clk);
    #1 chk(!f_CS_N, "flash read running");
    reset_dut;
    idle_chk;
    rd(12); chk(rv == 32'h0000_FF00, "CTRL reset");
    run(1, 32'h4000, 32'h1_1000, 32'd16, 32'h2); chk(rv == 32'h2, "flash read after reset");
    for (k = 0; k < 16; k = k + 1) chk(mem[2048 + 1024 + k / 4][8 * (k % 4) +: 8] == fl.r_Mem[16'h4000 + k], "byte after reset");
    chk(fl.r_Viol == 0 && cs_short == 0 && spi_viol == 0, "no protocol mistakes at all");

    if (errors == 0) $display("PASS %0d checks", total);
    else             $display("FAIL %0d of %0d checks", errors, total);
    $finish;
end

endmodule
