// RV_GPIO testbench, self-checking
// A model runs beside the block on every clock with its own two stage
// input sync, edge latch and registers. Directed tests for reset, SET,
// CLEAR, TOGGLE, byte enables, DIR, input sync delay, level and edge
// interrupts of both polarities, write 1 to clear, and the window edges.
// Then 8000 random clocks of pin changes and bus writes. A second
// instance with 32 pins and other reset values checks the parameters.
// The testbench makes i_Sel from the full address, the way RV_BUS does,
// so writes and reads outside the window are still checked.

module testbench();

reg         i_Clk = 1'b0;
reg         i_Rst = 1'b1;
reg  [31:0] i_Addr = 32'h0;
reg  [31:0] i_Wdata = 32'h0;
reg  [3:0]  i_Byte_Enable = 4'h0;
reg         i_Write = 1'b0;
reg  [31:0] i_GPIO_In = 32'h0;
wire [31:0] o_Rdata, o_GPIO_Out, o_GPIO_OE, o_IRQ_Pins;
wire        o_IRQ;
wire [31:0] b_Rdata, b_GPIO_Out, b_GPIO_OE, b_IRQ_Pins;
wire        b_IRQ;

// the bus decode, 40 byte window at each base
wire        a_Sel = (i_Addr - 32'h1000_0000) < 32'd40;
wire        b_Sel = (i_Addr - 32'h4000_0200) < 32'd40;

integer errors = 0;
integer total  = 0;
integer n, i;

RV_GPIO dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(a_Sel), .i_Addr(i_Addr[5:0]), .i_Wdata(i_Wdata), .i_Byte_Enable(i_Byte_Enable),
    .i_Write(i_Write), .i_GPIO_In(i_GPIO_In), .o_Rdata(o_Rdata), .o_GPIO_Out(o_GPIO_Out),
    .o_GPIO_OE(o_GPIO_OE), .o_IRQ_Pins(o_IRQ_Pins), .o_IRQ(o_IRQ)
);

RV_GPIO #(.P_PINS(32), .P_OUT_RESET(32'h1234_5678), .P_DIR_RESET(32'h00FF_00F0)) dut_b (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(b_Sel), .i_Addr(i_Addr[5:0]), .i_Wdata(i_Wdata), .i_Byte_Enable(i_Byte_Enable),
    .i_Write(i_Write), .i_GPIO_In(i_GPIO_In), .o_Rdata(b_Rdata), .o_GPIO_Out(b_GPIO_Out),
    .o_GPIO_OE(b_GPIO_OE), .o_IRQ_Pins(b_IRQ_Pins), .o_IRQ(b_IRQ)
);

always #5 i_Clk = ~i_Clk;

/* ---------- model, index 0 and 1 for the two instances ---------- */
reg [31:0] base [0:1], mask [0:1], out_rst [0:1], dir_rst [0:1];
reg [31:0] m_out [0:1], m_dir [0:1], s1 [0:1], s2 [0:1], s3 [0:1];
reg [31:0] m_en [0:1], m_edge [0:1], m_pol [0:1], m_ep [0:1];
reg [31:0] e_Rd, e_Pend, bm, bits, act, act_old, clr;
reg        e_Hit;

task model_reset(input integer k);
    begin
        m_out[k] = out_rst[k] & mask[k]; m_dir[k] = dir_rst[k] & mask[k];
        s1[k] = 0; s2[k] = 0; s3[k] = 0;
        m_en[k] = 0; m_edge[k] = 0; m_pol[k] = mask[k]; m_ep[k] = 0;
    end
endtask

task model_pend(input integer k);
    begin
        act = ~(s2[k] ^ m_pol[k]);
        e_Pend = ((m_edge[k] & m_ep[k]) | (~m_edge[k] & act)) & mask[k];
    end
endtask

task model_read(input integer k);
    reg [31:0] off;
    begin
        off = i_Addr - base[k];
        e_Hit = (off < 40);
        model_pend(k);
        e_Rd = 0;
        if (e_Hit) begin
            case (off & 32'h3C)
                0, 4, 8, 12: e_Rd = m_out[k];
                16: e_Rd = m_dir[k];
                20: e_Rd = s2[k];
                24: e_Rd = m_en[k];
                28: e_Rd = m_edge[k];
                32: e_Rd = m_pol[k];
                36: e_Rd = e_Pend;
                default: e_Rd = 0;
            endcase
        end
    end
endtask

// one clock of model state, called just before the rising edge
task model_clock(input integer k);
    reg [31:0] off;
    begin
        off = i_Addr - base[k];
        bm = {{8{i_Byte_Enable[3]}}, {8{i_Byte_Enable[2]}}, {8{i_Byte_Enable[1]}}, {8{i_Byte_Enable[0]}}};
        bits = i_Wdata & bm;
        act = ~(s2[k] ^ m_pol[k]);
        act_old = ~(s3[k] ^ m_pol[k]);
        clr = (i_Write && off < 40 && (off & 32'h3C) == 36) ? bits : 0;
        m_ep[k] = ((m_ep[k] & ~clr) | (act & ~act_old)) & mask[k];
        if (i_Write && off < 40) begin
            case (off & 32'h3C)
                0:  m_out[k]  = ((m_out[k] & ~bm) | bits) & mask[k];
                4:  m_out[k]  = (m_out[k] | bits) & mask[k];
                8:  m_out[k]  = m_out[k] & ~bits;
                12: m_out[k]  = (m_out[k] ^ bits) & mask[k];
                16: m_dir[k]  = ((m_dir[k] & ~bm) | bits) & mask[k];
                24: m_en[k]   = ((m_en[k] & ~bm) | bits) & mask[k];
                28: m_edge[k] = ((m_edge[k] & ~bm) | bits) & mask[k];
                32: m_pol[k]  = ((m_pol[k] & ~bm) | bits) & mask[k];
                default: ;
            endcase
        end
        s3[k] = s2[k]; s2[k] = s1[k]; s1[k] = i_GPIO_In & mask[k];
    end
endtask

task check_all(input [8*40-1:0] what);
    begin
        model_read(0);
        total = total + 1;
        if (o_Rdata !== e_Rd || o_GPIO_Out !== m_out[0] || o_GPIO_OE !== m_dir[0] ||
            o_IRQ_Pins !== (e_Pend & m_en[0]) || o_IRQ !== ((e_Pend & m_en[0]) != 0)) begin
            errors = errors + 1;
            if (errors < 12)
                $display("ERROR A %0s t=%0t addr=%h rd=%h/%h sel=%b/%b out=%h/%h oe=%h/%h irqp=%h/%h",
                    what, $time, i_Addr, o_Rdata, e_Rd, a_Sel, e_Hit, o_GPIO_Out, m_out[0],
                    o_GPIO_OE, m_dir[0], o_IRQ_Pins, e_Pend & m_en[0]);
        end
        model_read(1);
        total = total + 1;
        if (b_Rdata !== e_Rd || b_GPIO_Out !== m_out[1] || b_GPIO_OE !== m_dir[1] ||
            b_IRQ_Pins !== (e_Pend & m_en[1]) || b_IRQ !== ((e_Pend & m_en[1]) != 0)) begin
            errors = errors + 1;
            if (errors < 12)
                $display("ERROR B %0s t=%0t addr=%h rd=%h/%h sel=%b/%b out=%h/%h irqp=%h/%h",
                    what, $time, i_Addr, b_Rdata, e_Rd, b_Sel, e_Hit, b_GPIO_Out, m_out[1],
                    b_IRQ_Pins, e_Pend & m_en[1]);
        end
    end
endtask

task check_eq(input [8*48-1:0] what, input [31:0] got, input [31:0] exp);
    begin
        total = total + 1;
        if (got !== exp) begin
            errors = errors + 1;
            $display("ERROR %0s got %h expected %h", what, got, exp);
        end
    end
endtask

// one clock with the current inputs, model follows, then check
task step(input [8*40-1:0] what);
    begin
        model_clock(0); model_clock(1);
        @(posedge i_Clk); #1;
        check_all(what);
    end
endtask

task wr(input [31:0] a, input [31:0] d, input [3:0] be);
    begin
        i_Addr = a; i_Wdata = d; i_Byte_Enable = be; i_Write = 1'b1;
        step("write");
        i_Write = 1'b0; i_Byte_Enable = 4'h0;
    end
endtask

task rd(input [31:0] a);
    begin
        i_Addr = a; #1;
        check_all("read");
    end
endtask

task pins(input [31:0] v, input integer clocks);
    integer c;
    begin
        i_GPIO_In = v;
        for (c = 0; c < clocks; c = c + 1) step("pins");
    end
endtask

initial begin
    base[0] = 32'h1000_0000; mask[0] = 32'h0000_FFFF; out_rst[0] = 32'hFFFF_FFFF; dir_rst[0] = 0;
    base[1] = 32'h4000_0200; mask[1] = 32'hFFFF_FFFF; out_rst[1] = 32'h1234_5678; dir_rst[1] = 32'h00FF_00F0;
    model_reset(0); model_reset(1);
    #6; check_all("in reset");
    #20 i_Rst = 1'b0;
    #1; check_all("after reset");
    check_eq("reset OUT all ones, 16 pins", o_GPIO_Out, 32'h0000_FFFF);
    check_eq("reset DIR all inputs", o_GPIO_OE, 32'h0);
    check_eq("B reset OUT", b_GPIO_Out, 32'h1234_5678);
    check_eq("B reset DIR", b_GPIO_OE, 32'h00FF_00F0);

    /* ---------- outputs ---------- */
    wr(32'h1000_0010, 32'h0000_01FF, 4'hF);
    check_eq("DIR pins 0 to 8 out", o_GPIO_OE, 32'h1FF);
    wr(32'h1000_0008, 32'h0000_0001, 4'hF);
    check_eq("CLEAR pin 0 only", o_GPIO_Out, 32'hFFFE);
    wr(32'h1000_0004, 32'h0000_0001, 4'hF);
    check_eq("SET pin 0 only", o_GPIO_Out, 32'hFFFF);
    wr(32'h1000_000C, 32'h0000_0100, 4'hF);
    check_eq("TOGGLE LED pin 8", o_GPIO_Out, 32'hFEFF);
    wr(32'h1000_000C, 32'h0000_0100, 4'hF);
    check_eq("TOGGLE again", o_GPIO_Out, 32'hFFFF);
    wr(32'h1000_0000, 32'h0000_A5C3, 4'hF);
    check_eq("OUT write", o_GPIO_Out, 32'hA5C3);
    wr(32'h1000_0000, 32'h0000_0000, 4'h2);
    check_eq("OUT byte 1 only", o_GPIO_Out, 32'h00C3);
    wr(32'h1000_0008, 32'h0000_FFFF, 4'h1);
    check_eq("CLEAR byte 0 only", o_GPIO_Out, 32'h0000);
    wr(32'h1000_0004, 32'hFFFF_FFFF, 4'hF);
    check_eq("SET masked to 16 pins", o_GPIO_Out, 32'hFFFF);
    rd(32'h1000_0004); rd(32'h1000_0008); rd(32'h1000_000C);

    /* ---------- inputs, two clock sync ---------- */
    i_GPIO_In = 32'hFFFF_00E0;
    rd(32'h1000_0014);
    check_eq("IN before sync", o_Rdata, 32'h0);
    step("sync 1");
    check_eq("IN after 1 clock", o_Rdata, 32'h0);
    step("sync 2");
    check_eq("IN after 2 clocks, masked", o_Rdata, 32'h00E0);
    pins(32'h0, 3);

    /* ---------- level interrupts ---------- */
    wr(32'h1000_0020, 32'h0000_FF9F, 4'hF);    // pins 5 and 6 active low
    wr(32'h1000_0018, 32'h0000_00E0, 4'hF);    // enable 5 6 7
    check_eq("level active low pins idle low raise IRQ", o_IRQ_Pins, 32'h0060);
    pins(32'h0000_0060, 2);
    check_eq("level clears when pin goes inactive", o_IRQ_Pins, 32'h0);
    pins(32'h0000_00E0, 2);
    check_eq("pin 7 active high", o_IRQ_Pins, 32'h0080);
    wr(32'h1000_0024, 32'h0000_00FF, 4'hF);
    check_eq("level ignores PEND write", o_IRQ_Pins, 32'h0080);
    pins(32'h0000_0060, 3);

    /* ---------- edge interrupts ---------- */
    wr(32'h1000_001C, 32'h0000_00E0, 4'hF);
    wr(32'h1000_0024, 32'h0000_FFFF, 4'hF);
    check_eq("edge mode, nothing pending", o_IRQ_Pins, 32'h0);
    pins(32'h0000_0080, 1);
    pins(32'h0000_0080, 3);
    check_eq("rising edge on 7, falling on 5 and 6", o_IRQ_Pins, 32'h00E0);
    pins(32'h0000_0060, 3);
    check_eq("edge stays pending", o_IRQ_Pins, 32'h00E0);
    wr(32'h1000_0024, 32'h0000_0080, 4'hF);
    check_eq("write 1 clears pin 7 only", o_IRQ_Pins, 32'h0060);
    wr(32'h1000_0024, 32'h0000_0060, 4'h2);
    check_eq("clear with wrong byte does nothing", o_IRQ_Pins, 32'h0060);
    wr(32'h1000_0024, 32'h0000_0060, 4'h1);
    check_eq("cleared", o_IRQ, 1'b0);
    // edge and clear in the same clock, edge wins
    i_GPIO_In = 32'h0000_00E0; step("edge prep 1"); step("edge prep 2");
    i_Addr = 32'h1000_0024; i_Wdata = 32'h80; i_Byte_Enable = 4'hF; i_Write = 1'b1;
    step("clear same clock as edge");
    i_Write = 1'b0;
    check_eq("new edge beats clear", o_IRQ_Pins[7], 1'b1);
    wr(32'h1000_0024, 32'hFFFF_FFFF, 4'hF);
    wr(32'h1000_0018, 32'h0, 4'hF);
    check_eq("disabled pins, no IRQ", o_IRQ, 1'b0);
    rd(32'h1000_0024);

    /* ---------- window edges ---------- */
    rd(32'h1000_0028); check_eq("past window reads 0", o_Rdata, 32'h0);
    rd(32'h0FFF_FFFC); check_eq("below window reads 0", o_Rdata, 32'h0);
    rd(32'h1000_0040); check_eq("same low bits, wrong window reads 0", o_Rdata, 32'h0);
    wr(32'h1000_0028, 32'h0, 4'hF);
    check_eq("write past window changes nothing", o_GPIO_Out, 32'hFFFF);
    rd(32'h4000_0224); rd(32'h4000_0214);

    /* ---------- random ---------- */
    for (n = 0; n < 8000; n = n + 1) begin
        i_GPIO_In = ($random & 7) == 0 ? $random : i_GPIO_In;
        i = $random & 31;
        if (i < 10) begin
            i_Addr = (($random & 1) ? 32'h1000_0000 : 32'h4000_0200) + ((($random & 15) % 11) << 2);
            i_Wdata = $random; i_Byte_Enable = $random; i_Write = 1'b1;
        end
        else if (i == 10) begin
            i_Addr = $random; i_Wdata = $random; i_Byte_Enable = 4'hF; i_Write = 1'b1;
        end
        else begin
            i_Addr = (($random & 1) ? 32'h1000_0000 : 32'h4000_0200) + ((($random & 15) % 11) << 2);
            i_Write = 1'b0;
        end
        #1; check_all("random read");
        step("random");
        if ((n % 2000) == 1999) begin
            i_Rst = 1'b1; #1; model_reset(0); model_reset(1); check_all("random reset");
            @(negedge i_Clk); i_Rst = 1'b0;
        end
    end

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
