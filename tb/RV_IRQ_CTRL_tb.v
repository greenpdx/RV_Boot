// RV_IRQ_CTRL testbench, self-checking
// A model controller runs beside the block on every clock, with its own
// two-stage line delay, edge latch, enable and edge registers. Directed
// tests for reset, level lines, edge lines and write-1-to-clear, claim
// order, byte enables and lines above P_LINES, then 8000 random clocks
// of line changes and bus cycles. A second instance with 32 lines, all
// edge at reset and another base checks the parameters.

module testbench();

reg         i_Clk = 1'b0;
reg         i_Rst = 1'b1;
reg  [31:0] i_IRQ_Lines = 32'h0;
reg  [31:0] i_Addr = 32'h0;
reg  [31:0] i_Wdata = 32'h0;
reg  [3:0]  i_Byte_Enable = 4'h0;
reg         i_Write = 1'b0;
wire [31:0] o_Rdata, b_Rdata;
wire        o_MEIP, b_MEIP;

// the bus decode, 16 byte window at each base
wire        a_Sel = (i_Addr[31:4] == 28'h1000_600);
wire        b_Sel = (i_Addr[31:4] == 28'h4000_010);

integer errors = 0;
integer total  = 0;
integer n, k, u;

RV_IRQ_CTRL dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_IRQ_Lines(i_IRQ_Lines), .i_Sel(a_Sel), .i_Addr(i_Addr[3:0]), .i_Wdata(i_Wdata),
    .i_Byte_Enable(i_Byte_Enable), .i_Write(i_Write), .o_Rdata(o_Rdata), .o_MEIP(o_MEIP)
);

RV_IRQ_CTRL #(.P_LINES(32), .P_EDGE_RESET(32'hFFFF_FFFF)) dut_b (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_IRQ_Lines(i_IRQ_Lines), .i_Sel(b_Sel), .i_Addr(i_Addr[3:0]), .i_Wdata(i_Wdata),
    .i_Byte_Enable(i_Byte_Enable), .i_Write(i_Write), .o_Rdata(b_Rdata), .o_MEIP(b_MEIP)
);

always #5 i_Clk = ~i_Clk;

/* ---------- model, index 0 and 1 for the two instances ---------- */
reg [31:0] base [0:1], mask [0:1];
reg [31:0] d1 [0:1], d2 [0:1], d3 [0:1], ep [0:1], en [0:1], ed [0:1];
reg [31:0] pend, wm, e_Rd;
reg        e_Hit, e_Meip;

task model_pend(input integer i, output [31:0] p);
    begin
        p = ((ed[i] & ep[i]) | (~ed[i] & d2[i])) & mask[i];
    end
endtask

task model_read(input integer i);
    reg [31:0] off;
    integer j;
    begin
        off = i_Addr - base[i];
        e_Hit = (off < 16);
        model_pend(i, pend);
        e_Meip = ((pend & en[i]) != 0);
        e_Rd = 0;
        if (e_Hit) begin
            if ((off & 12) == 0)       e_Rd = pend;
            else if ((off & 12) == 4)  e_Rd = en[i];
            else if ((off & 12) == 8)  e_Rd = ed[i];
            else begin
                for (j = 31; j >= 0; j = j - 1)
                    if (pend[j] & en[i][j]) e_Rd = j + 1;
            end
        end
    end
endtask

task model_clock(input integer i);
    reg [31:0] off, rise, clr;
    begin
        off = i_Addr - base[i];
        wm = {{8{i_Byte_Enable[3]}}, {8{i_Byte_Enable[2]}}, {8{i_Byte_Enable[1]}}, {8{i_Byte_Enable[0]}}};
        rise = d2[i] & ~d3[i];
        clr = (i_Write && off < 16 && (off & 12) == 0) ? (i_Wdata & wm) : 0;
        ep[i] = ((ep[i] & ~clr) | rise) & mask[i];
        if (i_Write && off < 16 && (off & 12) == 4) en[i] = ((en[i] & ~wm) | (i_Wdata & wm)) & mask[i];
        if (i_Write && off < 16 && (off & 12) == 8) ed[i] = ((ed[i] & ~wm) | (i_Wdata & wm)) & mask[i];
        d3[i] = d2[i]; d2[i] = d1[i]; d1[i] = i_IRQ_Lines & mask[i];
    end
endtask

always @(posedge i_Clk) if (!i_Rst) begin model_clock(0); model_clock(1); end

task check_now;
    begin
        model_read(0);
        total = total + 1;
        if (o_Rdata !== e_Rd || a_Sel !== e_Hit || o_MEIP !== e_Meip) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("FAIL t=%0t addr=%h lines=%h rdata %h/%h hit %b/%b meip %b/%b",
                         $time, i_Addr, i_IRQ_Lines, o_Rdata, e_Rd, a_Sel, e_Hit, o_MEIP, e_Meip);
        end
        model_read(1);
        total = total + 1;
        if (b_Rdata !== e_Rd || b_Sel !== e_Hit || b_MEIP !== e_Meip) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("FAIL second instance t=%0t addr=%h rdata %h/%h meip %b/%b", $time, i_Addr, b_Rdata, e_Rd, b_MEIP, e_Meip);
        end
    end
endtask

/* one clock: lines and bus set at the falling edge, checked before and after the rising edge */
task cyc(input [31:0] lines, input [31:0] addr, input [31:0] data, input [3:0] be, input we);
    begin
        @(negedge i_Clk);
        i_IRQ_Lines = lines; i_Addr = addr; i_Wdata = data; i_Byte_Enable = be; i_Write = we;
        #1 check_now;
        @(posedge i_Clk);
        #1 check_now;
    end
endtask

localparam A = 32'h1000_6000;

initial begin
    base[0] = A;            mask[0] = 32'h0000_FFFF;
    base[1] = 32'h4000_0100; mask[1] = 32'hFFFF_FFFF;
    for (u = 0; u < 2; u = u + 1) begin
        d1[u] = 0; d2[u] = 0; d3[u] = 0; ep[u] = 0; en[u] = 0;
    end
    ed[0] = 0; ed[1] = 32'hFFFF_FFFF;
    #12 i_Rst = 1'b0;

    /* reset values */
    cyc(0, A, 0, 0, 0); cyc(0, A + 4, 0, 0, 0); cyc(0, A + 8, 0, 0, 0); cyc(0, A + 12, 0, 0, 0);
    /* level line 3, enabled, MEIP follows the line two clocks late */
    cyc(0, A + 4, 32'h0000_0008, 4'hF, 1);
    cyc(32'h8, A + 12, 0, 0, 0); cyc(32'h8, A + 12, 0, 0, 0); cyc(32'h8, A + 12, 0, 0, 0);
    cyc(32'h8, A, 32'h8, 4'hF, 1);                          // writing PENDING does not clear a level line
    cyc(0, A, 0, 0, 0); cyc(0, A, 0, 0, 0); cyc(0, A, 0, 0, 0);
    /* line 5 edge mode, one short pulse, stays pending until cleared */
    cyc(0, A + 8, 32'h20, 4'hF, 1); cyc(0, A + 4, 32'h28, 4'hF, 1);
    cyc(32'h20, A + 12, 0, 0, 0); cyc(0, A + 12, 0, 0, 0);
    for (k = 0; k < 4; k = k + 1) cyc(0, A + 12, 0, 0, 0);
    cyc(0, A, 32'h20, 4'h1, 1);                             // clear it
    cyc(0, A + 12, 0, 0, 0); cyc(0, A + 12, 0, 0, 0);
    /* claim order, lines 9 and 3 and 14, all level */
    cyc(0, A + 8, 0, 4'hF, 1); cyc(0, A + 4, 32'hFFFF, 4'hF, 1);
    cyc(32'h4208, A + 12, 0, 0, 0); cyc(32'h4208, A + 12, 0, 0, 0); cyc(32'h4208, A + 12, 0, 0, 0);
    cyc(32'h4200, A + 12, 0, 0, 0); cyc(32'h4000, A + 12, 0, 0, 0); cyc(32'h4000, A + 12, 0, 0, 0);
    /* byte enable, write enable byte 1 only */
    cyc(32'h4000, A + 4, 32'h0000_0000, 4'h2, 1); cyc(32'h4000, A + 4, 0, 0, 0);
    /* lines above 15 do nothing in the first instance, everything in the second */
    cyc(32'hFFFF_0000, A + 4, 32'hFFFF_FFFF, 4'hF, 1);
    for (k = 0; k < 4; k = k + 1) cyc(32'hFFFF_0000, 32'h4000_010C, 0, 0, 0);
    cyc(0, 32'h4000_0104, 32'hFFFF_FFFF, 4'hF, 1);
    for (k = 0; k < 4; k = k + 1) cyc(32'h8000_0000, 32'h4000_010C, 0, 0, 0);

    /* random */
    for (n = 0; n < 8000; n = n + 1) begin
        case ($random & 7)
            0, 1, 2: i_Addr = A + (($random & 3) << 2);
            3, 4:    i_Addr = 32'h4000_0100 + (($random & 3) << 2);
            5:       i_Addr = A + ($random & 31);
            default: i_Addr = $random;
        endcase
        cyc((n % 3 == 0) ? $random : i_IRQ_Lines, i_Addr, $random, $random, (($random & 3) == 0));
    end

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
