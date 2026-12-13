// RV_WDT_tb, self-checking. RV_WDT with P_PRE 2 (a tick every 4 clocks):
// reset values, the sticky start, the count, the kick sequence and wrong
// sequences, WARN and its interrupt, LOCK, the bite (o_Reset exactly 16
// clocks, EN off, BIT on), BIT kept until cleared, and the pin reset.
module testbench();
reg         i_Clk = 1'b0, i_Rst = 1'b1, i_Sel = 1'b0, i_Write = 1'b0;
reg  [3:0]  i_Addr = 4'h0;
reg  [31:0] i_Wdata = 32'h0;
wire [31:0] o_Rdata;
wire        o_IRQ, o_Reset;
integer     total = 0, errors = 0, k, n;
reg  [31:0] v, c0;
integer     bite_clocks = 0;   // clocks with o_Reset high, counted at each edge
always @(posedge i_Clk) if (o_Reset) bite_clocks = bite_clocks + 1;

RV_WDT #(.P_PRE(2), .P_LOAD(32'd100)) dut (.i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(i_Sel), .i_Addr(i_Addr),
    .i_Wdata(i_Wdata), .i_Write(i_Write), .o_Rdata(o_Rdata), .o_IRQ(o_IRQ), .o_Reset(o_Reset));
always #5 i_Clk = ~i_Clk;

task chk(input ok, input [8*48-1:0] what);
    begin
        total = total + 1;
        if (!ok) begin errors = errors + 1; $display("ERROR %0s at %0t", what, $time); end
    end
endtask
task wr(input [3:0] a, input [31:0] d);
    begin
        @(negedge i_Clk); i_Sel = 1; i_Write = 1; i_Addr = a; i_Wdata = d;
        @(negedge i_Clk); i_Sel = 0; i_Write = 0;
    end
endtask
task rd(input [3:0] a, output [31:0] d);
    begin
        @(negedge i_Clk); i_Sel = 1; i_Addr = a; #1 d = o_Rdata; i_Sel = 0;
    end
endtask
task kick;
    begin wr(4'h8, 32'hA5); wr(4'h8, 32'h5A); end
endtask

initial begin
    repeat (3) @(posedge i_Clk); @(negedge i_Clk); i_Rst = 0;
    /* reset values */
    rd(4'h0, v); chk(v == 0, "CTRL resets to 0");
    rd(4'h4, v); chk(v == 100, "LOAD resets to P_LOAD");
    chk(!o_Reset && !o_IRQ, "no reset or IRQ out of reset");
    repeat (50) @(posedge i_Clk);
    rd(4'hC, v); chk(v == 100, "COUNT holds while off");
    /* start: the count runs, one tick each 4 clocks */
    wr(4'h4, 32'd40);
    wr(4'h0, 32'h1);
    rd(4'hC, c0); chk(c0 == 40 || c0 == 39, "COUNT starts at LOAD");
    repeat (40) @(posedge i_Clk);
    rd(4'hC, v); chk(c0 - v >= 9 && c0 - v <= 11, "COUNT goes down a tick per 4 clocks");
    wr(4'h0, 32'h0);
    rd(4'h0, v); chk(v[0] == 1'b1, "EN can not be turned off");
    /* kicks */
    kick; rd(4'hC, v); chk(v >= 39, "A5 then 5A reloads COUNT");
    repeat (40) @(posedge i_Clk);
    wr(4'h8, 32'h5A); rd(4'hC, v); chk(v < 35, "5A alone does not reload");
    wr(4'h8, 32'hA5); wr(4'h8, 32'h00); wr(4'h8, 32'h5A); rd(4'hC, v); chk(v < 35, "A5, 00, 5A does not reload");
    wr(4'h8, 32'hA5); wr(4'h8, 32'h5A); rd(4'hC, v); chk(v >= 39, "A5, 5A after a wrong one reloads");
    rd(4'h8, v); chk(v == 0, "KICK reads 0");
    /* WARN below LOAD/4 = 10, the IRQ with WARNIE */
    wr(4'h0, 32'h5);                                   // EN and WARNIE
    rd(4'h0, v); chk(v[8] == 0 && !o_IRQ, "no WARN after a kick");
    n = 0; while (!o_IRQ && n < 400) begin @(posedge i_Clk); n = n + 1; end
    rd(4'hC, v); chk(o_IRQ && v < 10, "WARN and the IRQ below LOAD/4");
    wr(4'h0, 32'h105); #1 chk(!o_IRQ, "WARN clears by writing 1");
    kick;
    /* LOCK */
    wr(4'h0, 32'h3);                                   // LOCK, WARNIE 0
    wr(4'h4, 32'd7); rd(4'h4, v); chk(v == 40, "LOAD ignored once locked");
    wr(4'h0, 32'h4); rd(4'h0, v); chk(v[2] == 1'b0 && v[1] == 1'b1, "WARNIE frozen, LOCK sticky");
    /* the bite: no more kicks */
    bite_clocks = 0;
    n = 0; while (!o_Reset && n < 400) begin @(posedge i_Clk); n = n + 1; end
    chk(o_Reset, "bites when COUNT reaches 0");
    k = 0; while (o_Reset && k < 100) begin @(posedge i_Clk); k = k + 1; end
    repeat (3) @(posedge i_Clk);
    chk(bite_clocks == 16, "o_Reset lasts 16 clocks");
    rd(4'h0, v); chk(v[0] == 1'b0 && v[9] == 1'b1, "after the bite: EN off, BIT on");
    repeat (300) @(posedge i_Clk);
    chk(!o_Reset, "no second bite while off");
    rd(4'h0, v); chk(v[9] == 1'b1, "BIT stays until cleared");
    wr(4'h0, 32'h200); rd(4'h0, v); chk(v[9] == 1'b0, "BIT clears by writing 1");
    /* start again, bite again, then the pin reset clears everything */
    wr(4'h0, 32'h1);
    n = 0; while (!o_Reset && n < 400) begin @(posedge i_Clk); n = n + 1; end
    chk(o_Reset, "second start, second bite");
    @(negedge i_Clk); i_Rst = 1; repeat (2) @(negedge i_Clk); i_Rst = 0;
    chk(!o_Reset, "the pin reset ends a bite");
    rd(4'h0, v); chk(v == 0, "the pin reset clears CTRL and BIT");
    rd(4'h4, v); chk(v == 100, "the pin reset restores LOAD");

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end
endmodule
