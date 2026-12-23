// RV_UART testbench, self-checking
// dut and dut_b have a 16 byte TX FIFO, dut_c the 4 byte one of the chip.
// A TX monitor follows o_TX on every clock. It checks every bit lasts
// exactly DIV + 1 clocks with no glitch, the start and stop bits, the
// byte order against what was written, and that no byte starts while
// CTS has been inactive under flow control. An RX driver sends bytes
// on i_RX in real time, with baud error, bad stop bits and glitches.
// Directed tests cover reset values, the reset divider, FIFO full and
// empty, overrun, frame error, glitch reject, RTS and CTS, loopback,
// byte enables, interrupts and the window. Then a random run sends 160
// bytes each way at once with CTS toggling and RX baud error, and RTS
// must prevent any overrun. A second instance with other parameters
// has TX wired to RX and its own RTS wired to its own CTS.

module testbench();

reg         i_Clk = 1'b0;
reg         i_Rst = 1'b1;
reg  [31:0] i_Addr = 32'h0;
reg  [31:0] i_Wdata = 32'h0;
reg  [3:0]  i_Byte_Enable = 4'h0;
reg         i_Write = 1'b0;
reg         i_Read = 1'b0;
reg         i_RX = 1'b1;
reg         i_CTS_N = 1'b0;
wire [31:0] o_Rdata, b_Rdata;
wire        o_TX, o_RTS_N, o_IRQ;
wire        b_TX, b_RTS_N, b_IRQ;

// the bus decode, 16 byte window at each base
wire        a_Sel = (i_Addr[31:4] == 28'h1000_100);
wire        b_Sel = (i_Addr[31:4] == 28'h4000_030);

integer errors = 0;
integer total  = 0;
integer n, k, sent, got;

RV_UART #(.P_TX_DEPTH(5'd16)) dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(a_Sel), .i_Addr(i_Addr[3:0]), .i_Wdata(i_Wdata), .i_Byte_Enable(i_Byte_Enable),
    .i_Write(i_Write), .i_Read(i_Read), .i_RX(i_RX), .i_CTS_N(i_CTS_N),
    .o_Rdata(o_Rdata), .o_TX(o_TX), .o_RTS_N(o_RTS_N), .o_IRQ(o_IRQ)
);

/* the chip TX depth, 4 bytes. CTS high holds TX so the FIFO fills. */
reg         c_Sel = 1'b0, c_Write = 1'b0;
reg  [3:0]  c_Addr = 4'h0;
reg  [31:0] c_Wdata = 32'h0;
wire [31:0] c_Rdata;
wire        c_TX;
reg         c_Cts = 1'b1;
RV_UART #(.P_DIV_RESET(16'd1), .P_CTRL_RESET(5'b01000)) dut_c (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(c_Sel), .i_Addr(c_Addr), .i_Wdata(c_Wdata),
    .i_Byte_Enable(4'hF), .i_Write(c_Write), .i_Read(1'b0), .i_RX(1'b1), .i_CTS_N(c_Cts),
    .o_Rdata(c_Rdata), .o_TX(c_TX), .o_RTS_N(), .o_IRQ()
);
reg  [7:0]  c_Got;
task c_wr(input [3:0] a, input [31:0] d);
    begin
        @(negedge i_Clk); c_Sel = 1; c_Write = 1; c_Addr = a; c_Wdata = d;
        @(negedge i_Clk); c_Sel = 0; c_Write = 0;
    end
endtask
task c_status(output [31:0] v);
    begin
        @(negedge i_Clk); c_Sel = 1; c_Addr = 4'h4; #1 v = c_Rdata;
        @(negedge i_Clk); c_Sel = 0;
    end
endtask
task c_rx_byte;
    integer q;
    begin
        @(negedge c_TX); @(posedge i_Clk);                      /* middle of the start bit, 2 clocks a bit */
        for (q = 0; q < 8; q = q + 1) begin repeat (2) @(posedge i_Clk); #1 c_Got[q] = c_TX; end
        repeat (2) @(posedge i_Clk);
    end
endtask
task depth4_test;
    reg [31:0] v;
    integer q;
    begin
        for (q = 0; q < 6; q = q + 1) begin
            c_wr(4'h0, 8'hA0 + q);
            c_status(v);
            check_eq("depth 4 TX count", v[20:16], (q < 4) ? q + 1 : 4);
            check_eq("depth 4 TX full", v[0], q >= 3);
        end
        c_Cts = 1'b0;                                           /* let it send, bytes 4 and 5 were dropped */
        for (q = 0; q < 4; q = q + 1) begin
            c_rx_byte;
            check_eq("depth 4 byte order", c_Got, 8'hA0 + q);
        end
        repeat (40) @(posedge i_Clk);
        c_status(v);
        check_eq("depth 4 empty after", v[20:16], 0);
        check_eq("depth 4 TX idle", v[2:1], 2'b11);
    end
endtask

RV_UART #(.P_DIV_RESET(16'd4), .P_CTRL_RESET(5'b01000), .P_RTS_LEVEL(5'd4), .P_TX_DEPTH(5'd16)) dut_b (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(b_Sel), .i_Addr(i_Addr[3:0]), .i_Wdata(i_Wdata), .i_Byte_Enable(i_Byte_Enable),
    .i_Write(i_Write), .i_Read(i_Read), .i_RX(b_TX), .i_CTS_N(b_RTS_N),
    .o_Rdata(b_Rdata), .o_TX(b_TX), .o_RTS_N(b_RTS_N), .o_IRQ(b_IRQ)
);

always #5 i_Clk = ~i_Clk;

// watchdog, a normal run ends near 0.35 ms
initial begin
    #3000000;
    $display("FAILED, timeout with %0d errors", errors);
    $finish;
end

task check_eq(input [8*48-1:0] what, input [31:0] got_v, input [31:0] exp);
    begin
        total = total + 1;
        if (got_v !== exp) begin
            errors = errors + 1;
            if (errors < 20) $display("ERROR %0s got %h expected %h at %0t", what, got_v, exp, $time);
        end
    end
endtask

/* ---------- TX monitor ---------- */
integer    mon_P = 347;          // clocks per bit, DIV + 1
reg        mon_flow = 1'b0;      // flow control on in the DUT
reg        mon_on = 1'b1;
reg        mon_act = 1'b0;
reg        mon_next = 1'b0;      // a byte must start on the next clock
integer    mon_t;
reg [9:0]  mon_bits;
reg [2:0]  cts_hist = 3'b000;
reg [7:0]  txq [0:1023];
integer    txq_w = 0, txq_r = 0;

always @(posedge i_Clk) cts_hist <= {cts_hist[1:0], i_CTS_N};

always @(posedge i_Clk) begin
    #1;
    if (mon_on && !i_Rst) begin
        if (!mon_act) begin
            if (mon_next && o_TX !== 1'b0) begin
                errors = errors + 1;
                $display("ERROR TX gap between back to back bytes at %0t", $time);
            end
            mon_next = 1'b0;
            if (o_TX === 1'b0) begin
                mon_act = 1'b1; mon_t = 0; mon_bits = 10'b0;
                total = total + 1;
                if (mon_flow && cts_hist[2] === 1'b1) begin
                    errors = errors + 1;
                    $display("ERROR TX started with CTS inactive at %0t", $time);
                end
            end
            else if (o_TX !== 1'b1) begin
                errors = errors + 1;
                $display("ERROR TX line unknown at %0t", $time);
            end
        end
        else begin
            mon_t = mon_t + 1;
            if ((mon_t % mon_P) == 0) mon_bits[mon_t / mon_P] = o_TX;
            else if (o_TX !== mon_bits[mon_t / mon_P]) begin
                errors = errors + 1;
                if (errors < 20) $display("ERROR TX bit %0d changed inside its bit time at %0t", mon_t / mon_P, $time);
            end
            if (mon_t == 10 * mon_P - 1) begin
                mon_act = 1'b0;
                total = total + 1;
                if (mon_bits[9] !== 1'b1 || txq_r >= txq_w || mon_bits[8:1] !== txq[txq_r % 1024]) begin
                    errors = errors + 1;
                    if (errors < 20) $display("ERROR TX frame %h stop %b expected %h at %0t", mon_bits[8:1],
                                              mon_bits[9], txq[txq_r % 1024], $time);
                end
                txq_r = txq_r + 1;
                mon_next = (txq_r < txq_w) && (!mon_flow || cts_hist[1] === 1'b0);
            end
        end
    end
end

/* ---------- bus tasks ---------- */
task wr(input [31:0] a, input [31:0] d, input [3:0] be);
    begin
        @(negedge i_Clk);
        i_Addr = a; i_Wdata = d; i_Byte_Enable = be; i_Write = 1'b1;
        @(negedge i_Clk);
        i_Write = 1'b0; i_Byte_Enable = 4'h0;
    end
endtask

// write a TX byte, the monitor expects it only when TX was not full
task tx_byte(input [7:0] d);
    begin
        @(negedge i_Clk);
        i_Addr = 32'h1000_1004; #1;
        if (o_Rdata[0] == 1'b0) begin
            txq[txq_w % 1024] = d; txq_w = txq_w + 1;
        end
        i_Addr = 32'h1000_1000; i_Wdata = {24'hABCDEF, d}; i_Byte_Enable = 4'h1; i_Write = 1'b1;
        @(negedge i_Clk);
        i_Write = 1'b0; i_Byte_Enable = 4'h0;
    end
endtask

task rd_status(output [31:0] s);
    begin
        @(negedge i_Clk);
        i_Addr = 32'h1000_1004; #1; s = o_Rdata;
    end
endtask

// read and pop DATA, check it
task rx_read(input [8*48-1:0] what, input [31:0] exp);
    begin
        @(negedge i_Clk);
        i_Addr = 32'h1000_1000; #1;
        check_eq(what, o_Rdata, exp);
        i_Read = 1'b1;
        @(negedge i_Clk);
        i_Read = 1'b0;
    end
endtask

task rd_check(input [8*48-1:0] what, input [31:0] a, input [31:0] exp);
    begin
        @(negedge i_Clk);
        i_Addr = a; #1;
        check_eq(what, o_Rdata, exp);
    end
endtask

/* ---------- RX driver, real time, bit_ns per bit ---------- */
task rx_send(input [7:0] d, input integer bit_ns, input stop);
    integer b;
    begin
        i_RX = 1'b0; #(bit_ns);
        for (b = 0; b < 8; b = b + 1) begin
            i_RX = d[b]; #(bit_ns);
        end
        i_RX = stop; #(bit_ns);
        i_RX = 1'b1;
    end
endtask

task clocks(input integer c);
    integer i;
    begin
        for (i = 0; i < c; i = i + 1) @(posedge i_Clk);
    end
endtask

task wait_tx_done;
    begin
        while (txq_r < txq_w || mon_act) @(posedge i_Clk);
        clocks(4);
    end
endtask

reg [31:0] st;
reg [7:0]  rxq [0:1023];
integer    rxq_w, rxq_r, bit_ns;

initial begin
    clocks(2);
    #1;
    check_eq("reset STATUS", dut.o_Rdata, 32'h0);
    i_Addr = 32'h1000_1004; #1;
    check_eq("STATUS in reset, TX empty and idle", o_Rdata, 32'h0000_0006);
    @(negedge i_Clk) i_Rst = 1'b0;
    rd_check("reset CTRL", 32'h1000_1008, 32'h0);
    rd_check("reset BAUD 346", 32'h1000_100C, 32'd346);
    rd_check("DATA empty, bit 31", 32'h1000_1000, 32'h8000_0000);
    i_Addr = 32'h4000_0308; #1; check_eq("B reset CTRL flow on", b_Rdata, 32'h8);
    i_Addr = 32'h4000_030C; #1; check_eq("B reset BAUD", b_Rdata, 32'd4);
    check_eq("RTS low with flow off", o_RTS_N, 1'b0);
    check_eq("TX idle high", o_TX, 1'b1);

    /* one byte at the reset divider, 347 clocks a bit */
    tx_byte(8'h55);
    wait_tx_done;

    /* faster divider for the rest */
    wr(32'h1000_100C, 32'hFFFF_0007, 4'h1);
    rd_check("BAUD byte 0 only", 32'h1000_100C, 32'h0000_0107);
    wr(32'h1000_100C, 32'h0000_0000, 4'h2);
    rd_check("BAUD byte 1 write", 32'h1000_100C, 32'h0000_0007);
    mon_P = 8;
    tx_byte(8'hA3); tx_byte(8'h00); tx_byte(8'hFF);
    wait_tx_done;
    rd_status(st);
    check_eq("TX empty and idle after send", st[2:0], 3'b110);

    /* FIFO full, held by CTS */
    wr(32'h1000_1008, 32'h8, 4'h1);
    mon_flow = 1'b1;
    @(negedge i_Clk) i_CTS_N = 1'b1;
    clocks(4);
    for (k = 0; k < 16; k = k + 1) tx_byte(k * 17);
    rd_status(st);
    check_eq("TX full, count 16", {st[20:16], st[0]}, {5'd16, 1'b1});
    tx_byte(8'h99);
    rd_status(st);
    check_eq("17th byte dropped", st[20:16], 5'd16);
    clocks(100);
    check_eq("nothing sent while CTS inactive", txq_r, 4);
    @(negedge i_Clk) i_CTS_N = 1'b0;
    clocks(8 * 10 * 3 + 20);
    @(negedge i_Clk) i_CTS_N = 1'b1;
    clocks(8 * 10 * 3);
    check_eq("CTS stop lets the current byte finish only", txq_r - 4 <= 5 && txq_r - 4 >= 3, 1);
    @(negedge i_Clk) i_CTS_N = 1'b0;
    wait_tx_done;
    check_eq("all 16 sent", txq_r, 20);

    /* RX basic, bit time 80 ns is DIV 7 at 10 ns clock */
    rx_send(8'h5A, 80, 1'b1);
    clocks(20);
    rd_status(st);
    check_eq("RX has data, count 1", {st[12:8], st[3]}, {5'd1, 1'b1});
    rx_read("RX byte 5A", 32'h0000_005A);
    rd_check("RX empty again", 32'h1000_1000, 32'h8000_0000);
    rx_send(8'h81, 78, 1'b1); rx_send(8'h7E, 82, 1'b1);   // 2.5 percent fast and slow
    clocks(20);
    rx_read("RX fast baud", 32'h81);
    rx_read("RX slow baud", 32'h7E);
    // pop with i_Read only at the DATA address
    rx_send(8'h11, 80, 1'b1); clocks(20);
    @(negedge i_Clk) i_Addr = 32'h1000_1004; i_Read = 1'b1;
    @(negedge i_Clk) i_Read = 1'b0;
    rx_read("read of STATUS does not pop", 32'h11);

    /* glitch reject, low for under half a bit */
    i_RX = 1'b0; #30; i_RX = 1'b1;
    clocks(200);
    rd_status(st);
    check_eq("glitch gives no byte and no error", {st[12:8], st[6:5]}, 7'd0);

    /* frame error */
    rx_send(8'hC3, 80, 1'b0);
    clocks(40);
    rd_status(st);
    check_eq("frame error set, byte dropped", {st[12:8], st[6]}, {5'd0, 1'b1});
    wr(32'h1000_1004, 32'h40, 4'h2);
    rd_status(st);
    check_eq("clear needs byte 0", st[6], 1'b1);
    wr(32'h1000_1004, 32'h40, 4'h1);
    rd_status(st);
    check_eq("frame error cleared", st[6], 1'b0);

    /* overrun, flow off so RTS stays low */
    wr(32'h1000_1008, 32'h0, 4'h1);
    mon_flow = 1'b0;
    for (k = 0; k < 16; k = k + 1) begin
        rx_send(8'h20 + k, 80, 1'b1);
        check_eq("RTS stays low with flow off", o_RTS_N, 1'b0);
    end
    rx_send(8'h00, 80, 1'b0);
    clocks(20);
    rd_status(st);
    check_eq("bad stop with RX full is frame error only", st[6:5], 2'b10);
    wr(32'h1000_1004, 32'h40, 4'h1);
    rx_send(8'h30, 80, 1'b1);
    clocks(20);
    rd_status(st);
    check_eq("RX full and overrun", {st[12:8], st[5], st[4]}, {5'd16, 1'b1, 1'b1});
    for (k = 0; k < 16; k = k + 1) rx_read("first 16 kept", 8'h20 + k);
    wr(32'h1000_1004, 32'h20, 4'h1);
    rd_status(st);
    check_eq("overrun cleared", st[5], 1'b0);

    /* RTS with flow on, level 12 */
    wr(32'h1000_1008, 32'h8, 4'h1);
    mon_flow = 1'b1;
    for (k = 0; k < 11; k = k + 1) rx_send(k, 80, 1'b1);
    clocks(20);
    check_eq("RTS low at 11 bytes", o_RTS_N, 1'b0);
    rx_send(8'hEE, 80, 1'b1);
    clocks(20);
    check_eq("RTS high at 12 bytes", o_RTS_N, 1'b1);
    rx_read("drain 0", 0);
    clocks(2);
    check_eq("RTS low again at 11", o_RTS_N, 1'b0);
    for (k = 1; k < 11; k = k + 1) rx_read("drain", k);
    rx_read("drain EE", 8'hEE);

    /* interrupts */
    wr(32'h1000_1008, 32'h1, 4'h1);
    mon_flow = 1'b0;
    check_eq("RX IRQ off when empty", o_IRQ, 1'b0);
    rx_send(8'h42, 80, 1'b1); clocks(20);
    check_eq("RX IRQ on data", o_IRQ, 1'b1);
    rx_read("RX IRQ byte", 8'h42);
    check_eq("RX IRQ off after read", o_IRQ, 1'b0);
    wr(32'h1000_1008, 32'h2, 4'h1);
    check_eq("TX empty IRQ", o_IRQ, 1'b1);
    tx_byte(8'h3C);
    check_eq("TX IRQ off while FIFO has data", o_IRQ, 1'b0);
    clocks(3);
    check_eq("TX IRQ on once byte is in the shifter", o_IRQ, 1'b1);
    wait_tx_done;
    wr(32'h1000_1008, 32'h4, 4'h1);
    check_eq("error IRQ off with no error", o_IRQ, 1'b0);
    rx_send(8'h00, 80, 1'b0); clocks(40);
    check_eq("error IRQ on frame error", o_IRQ, 1'b1);
    wr(32'h1000_1004, 32'h60, 4'h1);
    check_eq("error IRQ off after clear", o_IRQ, 1'b0);
    wr(32'h1000_1008, 32'h0, 4'h1);

    /* loopback, pin TX stays high, RX pin ignored */
    wr(32'h1000_1008, 32'h10, 4'h1);
    mon_on = 1'b0;
    i_RX = 1'b0;
    for (k = 0; k < 5; k = k + 1) wr(32'h1000_1000, 8'hB0 + k, 4'h1);
    for (n = 0; n < 500; n = n + 1) begin
        @(posedge i_Clk); #1;
        if (o_TX !== 1'b1) begin errors = errors + 1; $display("ERROR TX pin moved in loopback"); n = 500; end
    end
    total = total + 1;
    i_RX = 1'b1;
    for (k = 0; k < 5; k = k + 1) rx_read("loopback byte", 8'hB0 + k);
    wr(32'h1000_1008, 32'h0, 4'h1);
    clocks(4);
    mon_on = 1'b1;

    /* window */
    rd_check("past window reads 0", 32'h1000_1010, 32'h0);
    rd_check("same low bits, wrong window reads 0", 32'h1000_2000, 32'h0);
    wr(32'h1000_1010, 32'h0, 4'hF);
    rd_check("write past window does nothing", 32'h1000_100C, 32'd7);
    wr(32'h1000_2000, 32'h55, 4'h1);
    rd_status(st);
    check_eq("DATA write outside the window sends nothing", st[20:16], 5'd0);
    rx_send(8'h3A, 80, 1'b1); clocks(20);
    @(negedge i_Clk) i_Addr = 32'h1000_2000; i_Read = 1'b1;
    @(negedge i_Clk) i_Read = 1'b0;
    rx_read("read outside the window does not pop", 8'h3A);
    wr(32'h1000_1000, 32'h77, 4'h2);
    rd_status(st);
    check_eq("DATA write without byte 0 ignored", st[20:16], 5'd0);

    /* second instance, self loop, own RTS holds its own CTS */
    for (k = 0; k < 10; k = k + 1) wr(32'h4000_0300, 8'hC0 + k, 4'h1);
    clocks(800);
    i_Addr = 32'h4000_0304; #1;
    check_eq("B stops near level 4", b_Rdata[12:8] >= 4 && b_Rdata[12:8] <= 6, 1);
    check_eq("B no overrun", b_Rdata[5], 1'b0);
    check_eq("B RTS high", b_RTS_N, 1'b1);
    for (k = 0; k < 10; k = k + 1) begin
        while (b_Rdata[31] == 1'b1) begin @(negedge i_Clk); i_Addr = 32'h4000_0300; #1; end
        @(negedge i_Clk); i_Addr = 32'h4000_0300; #1;
        check_eq("B loop byte", b_Rdata, 8'hC0 + k);
        i_Read = 1'b1; @(negedge i_Clk); i_Read = 1'b0; #1;
    end

    /* random, both ways at once */
    wr(32'h1000_1008, 32'h8, 4'h1);
    mon_flow = 1'b1;
    rxq_w = 0; rxq_r = 0; sent = 0; got = 0;
    fork
        begin   // RX sender, obeys RTS
            for (n = 0; n < 160; n = n + 1) begin
                while (o_RTS_N) @(posedge i_Clk);
                bit_ns = 78 + ($random & 3);
                rxq[rxq_w] = $random; rxq_w = rxq_w + 1;
                rx_send(rxq[rxq_w - 1], bit_ns, 1'b1);
                #(($random & 255));
            end
        end
        begin   // CTS from the far end
            while (got < 160 || sent < 160) begin
                #(10 * (1 + ($random & 255)));
                i_CTS_N = ($random & 3) == 0;
            end
            i_CTS_N = 1'b0;
        end
        begin   // CPU, slow random reads and writes
            while (got < 160 || sent < 160) begin
                k = $random & 15;
                if (k < 3 && sent < 160) begin
                    rd_status(st);
                    if (!st[0]) begin tx_byte($random); sent = sent + 1; end
                end
                else if (k < 5) begin
                    @(negedge i_Clk); i_Addr = 32'h1000_1000; #1;
                    if (!o_Rdata[31]) begin
                        check_eq("random RX byte", o_Rdata, rxq[rxq_r]);
                        rxq_r = rxq_r + 1; got = got + 1;
                        i_Read = 1'b1; @(negedge i_Clk); i_Read = 1'b0;
                    end
                end
                else clocks($random & 63);
            end
        end
    join
    wait_tx_done;
    rd_status(st);
    check_eq("random no overrun or frame error", st[6:5], 2'b00);
    check_eq("random all TX sent", txq_r, txq_w);

    depth4_test;

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
