// RV_SPI testbench, self-checking
// A device model follows o_SCK on every clock in the mode the test set.
// It checks the idle level, that edge k comes exactly k * (DIV + 1)
// clocks after the start, that there are exactly 16 edges, that MOSI
// only moves on the edges where the mode says it may, and it samples
// MOSI and drives MISO the way a real device does. Each transfer then
// checks BUSY right before and after 17 * (DIV + 1) clocks, DONE, the
// byte the device got and the byte the block read. Directed tests for
// reset, the reset divider, all four modes, MSB and LSB first, writes
// while busy, DONE clearing, the interrupt and the window, then 300
// random transfers. A second instance with MISO tied to MOSI checks the
// parameters.

module testbench();

reg         i_Clk = 1'b0;
reg         i_Rst = 1'b1;
reg  [31:0] i_Addr = 32'h0;
reg  [31:0] i_Wdata = 32'h0;
reg  [3:0]  i_Byte_Enable = 4'h0;
reg         i_Write = 1'b0;
reg         i_Read = 1'b0;
reg         i_MISO = 1'b0;
wire [31:0] o_Rdata, b_Rdata;
wire        o_SCK, o_MOSI, o_IRQ;
wire        b_SCK, b_MOSI, b_IRQ;

// the bus decode, 16 byte window at each base
wire        a_Sel = (i_Addr[31:4] == 28'h1000_300);
wire        b_Sel = (i_Addr[31:4] == 28'h4000_040);

integer errors = 0;
integer total  = 0;
integer n, k;

RV_SPI dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(a_Sel), .i_Addr(i_Addr[3:0]), .i_Wdata(i_Wdata), .i_Byte_Enable(i_Byte_Enable),
    .i_Write(i_Write), .i_Read(i_Read), .i_MISO(i_MISO),
    .o_Rdata(o_Rdata), .o_SCK(o_SCK), .o_MOSI(o_MOSI), .o_IRQ(o_IRQ)
);

RV_SPI #(.P_DIV_RESET(16'd2)) dut_b (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(b_Sel), .i_Addr(i_Addr[3:0]), .i_Wdata(i_Wdata), .i_Byte_Enable(i_Byte_Enable),
    .i_Write(i_Write), .i_Read(i_Read), .i_MISO(b_MOSI),
    .o_Rdata(b_Rdata), .o_SCK(b_SCK), .o_MOSI(b_MOSI), .o_IRQ(b_IRQ)
);

always #5 i_Clk = ~i_Clk;

initial begin
    #2000000;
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

task bad(input [8*48-1:0] what);
    begin
        errors = errors + 1;
        if (errors < 20) $display("ERROR %0s at %0t", what, $time);
    end
endtask

/* ---------- device model ---------- */
integer    m_div = 49;
reg        m_cpol = 1'b0, m_cpha = 1'b0, m_lsb = 1'b0;
reg        start_req = 1'b0;
reg        sl_act = 1'b0;
integer    sl_clk, sl_edges, sl_lead, sl_trail;
reg [7:0]  sl_out, sl_in, exp_d;
reg        sck_prev, mosi_prev, lead, sample_edge;

always @(posedge i_Clk) begin
    #1;
    if (start_req) begin
        start_req = 1'b0;
        sl_act = 1'b1; sl_clk = 0; sl_edges = 0; sl_lead = 0; sl_trail = 0; sl_in = 8'h00;
        total = total + 1;
        if (o_SCK !== m_cpol) bad("SCK not at CPOL at start");
        if (o_MOSI !== (m_lsb ? exp_d[0] : exp_d[7])) bad("MOSI first bit not ready at start");
        if (!m_cpha) i_MISO = m_lsb ? sl_out[0] : sl_out[7];
        else         i_MISO = $random;
        sck_prev = o_SCK; mosi_prev = o_MOSI;
    end
    else if (sl_act) begin
        sl_clk = sl_clk + 1;
        if (o_SCK !== sck_prev) begin
            sl_edges = sl_edges + 1;
            total = total + 1;
            if (sl_clk != sl_edges * (m_div + 1)) bad("SCK edge at the wrong clock");
            lead = (o_SCK !== m_cpol) ? 1'b1 : 1'b0;
            if (lead != sl_edges[0]) bad("SCK edge direction wrong");
            sample_edge = lead ^ m_cpha;
            if (lead) sl_lead = sl_lead + 1; else sl_trail = sl_trail + 1;
            if (sample_edge) begin
                // a device samples MOSI as it was just before the edge
                sl_in = m_lsb ? {mosi_prev, sl_in[7:1]} : {sl_in[6:0], mosi_prev};
                if (o_MOSI !== mosi_prev) bad("MOSI moved on a sample edge");
            end
            else begin
                if (!m_cpha && sl_trail < 8) i_MISO = m_lsb ? sl_out[sl_trail] : sl_out[7 - sl_trail];
                if (m_cpha && sl_lead <= 8)  i_MISO = m_lsb ? sl_out[sl_lead - 1] : sl_out[8 - sl_lead];
            end
        end
        else if (o_MOSI !== mosi_prev) bad("MOSI moved with no SCK edge");
        if (sl_edges > 16) bad("more than 16 SCK edges");
        if (sl_clk >= 17 * (m_div + 1)) sl_act = 1'b0;
        sck_prev = o_SCK; mosi_prev = o_MOSI;
    end
    else if (!i_Rst && o_SCK !== m_cpol) bad("SCK not idle at CPOL");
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

task rd_check(input [8*48-1:0] what, input [31:0] a, input [31:0] exp);
    begin
        @(negedge i_Clk);
        i_Addr = a; #1;
        check_eq(what, o_Rdata, exp);
    end
endtask

task set_mode(input cpol, input cpha, input lsb, input integer div);
    begin
        @(negedge i_Clk);
        i_Addr = 32'h1000_3008; i_Wdata = {28'b0, lsb, 1'b0, cpol, cpha}; i_Byte_Enable = 4'h1; i_Write = 1'b1;
        m_cpol = cpol; m_cpha = cpha; m_lsb = lsb;
        @(negedge i_Clk);
        i_Write = 1'b0;
        wr(32'h1000_300C, div, 4'h3);
        m_div = div;
    end
endtask

// full transfer with every check
task xfer(input [7:0] d, input [7:0] s);
    integer c;
    begin
        exp_d = d; sl_out = s;
        @(negedge i_Clk);
        i_Addr = 32'h1000_3000; i_Wdata = {24'h5A5A5A, d}; i_Byte_Enable = 4'h1; i_Write = 1'b1;
        start_req = 1'b1;
        @(negedge i_Clk);
        i_Write = 1'b0; i_Byte_Enable = 4'h0; i_Addr = 32'h1000_3004; #1;
        check_eq("BUSY set, DONE cleared at start", o_Rdata, 32'h1);
        for (c = 0; c < 17 * (m_div + 1) - 1; c = c + 1) @(negedge i_Clk);
        #1; check_eq("still BUSY one clock before the end", o_Rdata, 32'h1);
        @(negedge i_Clk); #1;
        check_eq("BUSY drops, DONE set", o_Rdata, 32'h2);
        check_eq("16 SCK edges", sl_edges, 16);
        check_eq("device got the byte", sl_in, d);
        i_Addr = 32'h1000_3000; #1;
        check_eq("block read the device byte", o_Rdata, s);
    end
endtask

reg [7:0] d8, s8;

initial begin
    #6;
    i_Addr = 32'h1000_3004; #1;
    check_eq("STATUS in reset", o_Rdata, 32'h0);
    check_eq("SCK low in reset", o_SCK, 1'b0);
    @(negedge i_Clk) i_Rst = 1'b0;
    rd_check("reset CTRL", 32'h1000_3008, 32'h0);
    rd_check("reset DIV 49", 32'h1000_300C, 32'd49);
    rd_check("reset DATA", 32'h1000_3000, 32'h0);
    i_Addr = 32'h4000_040C; #1; check_eq("B reset DIV", b_Rdata, 32'd2);

    /* one transfer at the reset divider, mode 0 */
    xfer(8'hA5, 8'h3C);

    /* all modes, both orders, a few dividers */
    for (n = 0; n < 24; n = n + 1) begin
        set_mode(n[0], n[1], n[2], (n / 8) * 2);
        xfer(8'h81 ^ n, 8'hC6 ^ (n * 13));
        xfer(8'h00, 8'hFF);
        xfer(8'hFF, 8'h00);
    end

    /* writes while busy are ignored */
    set_mode(1'b0, 1'b0, 1'b0, 3);
    exp_d = 8'h96; sl_out = 8'h69;
    @(negedge i_Clk);
    i_Addr = 32'h1000_3000; i_Wdata = 32'h96; i_Byte_Enable = 4'h1; i_Write = 1'b1; start_req = 1'b1;
    @(negedge i_Clk); i_Write = 1'b0;
    wr(32'h1000_3000, 32'h11, 4'h1);
    wr(32'h1000_3008, 32'hF, 4'h1);
    wr(32'h1000_300C, 32'h0, 4'h3);
    for (k = 0; k < 17 * 4 + 4; k = k + 1) @(negedge i_Clk);
    check_eq("DATA write while busy ignored", sl_in, 8'h96);
    rd_check("CTRL write while busy ignored", 32'h1000_3008, 32'h0);
    rd_check("DIV write while busy ignored", 32'h1000_300C, 32'd3);
    rd_check("byte from the device", 32'h1000_3000, 32'h69);

    /* DONE clearing */
    rd_check("DONE set", 32'h1000_3004, 32'h2);
    @(negedge i_Clk) i_Addr = 32'h1000_3004; i_Read = 1'b1;
    @(negedge i_Clk) i_Read = 1'b0; #1;
    check_eq("read of STATUS with i_Read keeps DONE", o_Rdata, 32'h2);
    @(negedge i_Clk) i_Addr = 32'h1000_3000; #1;
    @(negedge i_Clk) i_Addr = 32'h1000_3004; #1;
    check_eq("DATA read without i_Read keeps DONE", o_Rdata, 32'h2);
    @(negedge i_Clk) i_Addr = 32'h1000_3000; i_Read = 1'b1;
    @(negedge i_Clk) i_Read = 1'b0; i_Addr = 32'h1000_3004; #1;
    check_eq("DATA read with i_Read clears DONE", o_Rdata, 32'h0);
    xfer(8'h12, 8'h34);
    wr(32'h1000_3004, 32'h2, 4'h2);
    rd_check("STATUS clear needs byte 0", 32'h1000_3004, 32'h2);
    wr(32'h1000_3004, 32'h1, 4'h1);
    rd_check("STATUS write of bit 0 keeps DONE", 32'h1000_3004, 32'h2);
    wr(32'h1000_3004, 32'h2, 4'h1);
    rd_check("STATUS write 1 clears DONE", 32'h1000_3004, 32'h0);

    /* interrupt */
    wr(32'h1000_3008, 32'h4, 4'h1);
    m_cpol = 0; m_cpha = 0; m_lsb = 0;
    check_eq("IRQ off before transfer", o_IRQ, 1'b0);
    xfer(8'h55, 8'hAA);
    check_eq("IRQ on DONE", o_IRQ, 1'b1);
    wr(32'h1000_3004, 32'h2, 4'h1);
    check_eq("IRQ off after clear", o_IRQ, 1'b0);
    xfer(8'h55, 8'hAA);
    wr(32'h1000_3008, 32'h0, 4'h1);
    check_eq("IRQ off when disabled", o_IRQ, 1'b0);

    /* window and byte enables */
    rd_check("past window reads 0", 32'h1000_3010, 32'h0);
    rd_check("same low bits, wrong window reads 0", 32'h1000_4004, 32'h0);
    wr(32'h1000_300C, 32'h0000_1205, 4'h1);
    rd_check("DIV byte 0 only", 32'h1000_300C, 32'h0000_0005);
    wr(32'h1000_300C, 32'h0000_0100, 4'h2);
    rd_check("DIV byte 1", 32'h1000_300C, 32'h0000_0105);
    wr(32'h1000_300C, 32'h0000_0001, 4'h3);
    m_div = 1;
    wr(32'h1000_3004, 32'h2, 4'h1);
    wr(32'h1000_3000, 32'h77, 4'h2);
    rd_check("DATA write without byte 0 starts nothing", 32'h1000_3004, 32'h0);
    wr(32'h1000_3010, 32'h77, 4'hF);
    rd_check("write past window starts nothing", 32'h1000_3004, 32'h0);
    wr(32'h1000_4000, 32'h77, 4'h1);
    rd_check("DATA write outside the window starts nothing", 32'h1000_3004, 32'h0);
    xfer(8'h3C, 8'hC3);
    @(negedge i_Clk) i_Addr = 32'h1000_4000; i_Read = 1'b1;
    @(negedge i_Clk) i_Read = 1'b0;
    rd_check("read outside the window keeps DONE", 32'h1000_3004, 32'h2);
    wr(32'h1000_3004, 32'h2, 4'h1);

    /* second instance, MISO tied to MOSI */
    for (k = 0; k < 2; k = k + 1) begin
        wr(32'h4000_0408, k ? 32'h3 : 32'h0, 4'h1);
        wr(32'h4000_0400, 32'hC3 + k, 4'h1);
        for (n = 0; n < 60; n = n + 1) @(negedge i_Clk);
        i_Addr = 32'h4000_0404; #1; check_eq("B DONE", b_Rdata, 32'h2);
        i_Addr = 32'h4000_0400; #1; check_eq("B loop byte", b_Rdata, 32'hC3 + k);
        check_eq("B SCK idle at CPOL", b_SCK, k);
    end

    /* random */
    for (n = 0; n < 300; n = n + 1) begin
        set_mode($random, $random, $random, $random & 3);
        d8 = $random; s8 = $random;
        xfer(d8, s8);
        if (($random & 3) == 0) for (k = 0; k < ($random & 7); k = k + 1) @(negedge i_Clk);
    end

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
