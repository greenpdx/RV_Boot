// RV_TIMER testbench, self-checking
// A model timer runs beside the block every clock. Directed tests for
// reset values, every register, byte writes, MTIP turning on and off
// across a 32-bit carry, then 6000 random bus cycles that hit the
// registers, the rest of the window and addresses outside it. A second
// instance with another base and P_DIV = 3 checks the parameters.

module testbench();

reg         i_Clk = 1'b0;
reg         i_Rst = 1'b1;
reg  [31:0] i_Addr = 32'h0;
reg  [31:0] i_Wdata = 32'h0;
reg  [3:0]  i_Byte_Enable = 4'h0;
reg         i_Write = 1'b0;
wire [31:0] o_Rdata, b_Rdata;
wire        o_MTIP, o_MSIP, b_MTIP, b_MSIP;

// the bus decode, 48 KB window at each base
wire        a_Sel = (i_Addr[31:16] == 16'h0200) && (i_Addr[15:14] != 2'b11);
wire        b_Sel = (i_Addr[31:16] == 16'h1000) && (i_Addr[15:14] != 2'b11);

integer errors = 0;
integer total  = 0;
integer n, k;

RV_TIMER dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(a_Sel), .i_Addr(i_Addr[15:0]), .i_Wdata(i_Wdata),
    .i_Byte_Enable(i_Byte_Enable), .i_Write(i_Write),
    .o_Rdata(o_Rdata), .o_MTIP(o_MTIP), .o_MSIP(o_MSIP)
);

RV_TIMER #(.P_DIV(16'd3)) dut_b (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(b_Sel), .i_Addr(i_Addr[15:0]), .i_Wdata(i_Wdata),
    .i_Byte_Enable(i_Byte_Enable), .i_Write(i_Write),
    .o_Rdata(b_Rdata), .o_MTIP(b_MTIP), .o_MSIP(b_MSIP)
);

always #5 i_Clk = ~i_Clk;

/* ---------- model, one per instance ---------- */
reg [63:0] m_Time [0:1];
reg [63:0] m_Cmp  [0:1];
reg        m_Sip  [0:1];
integer    m_Div  [0:1];
reg [31:0] base   [0:1];
integer    div    [0:1];

/* which model register an address points at, for base b:
   0 none, 1 msip, 2 cmp lo, 3 cmp hi, 4 time lo, 5 time hi, 6 other word in the window */
task which(input [31:0] addr, input [31:0] b, output integer w);
    reg [31:0] off;
    begin
        off = addr - b;
        w = 0;
        if (addr >= b && off < 32'hC000) begin
            case (off & 32'hFFFC)
                32'h0000: w = 1;
                32'h4000: w = 2;
                32'h4004: w = 3;
                32'hBFF8: w = 4;
                32'hBFFC: w = 5;
                default:  w = 6;
            endcase
        end
    end
endtask

/* keep the bytes that are not written */
task merge(inout [31:0] old, input [31:0] d, input [3:0] be);
    integer j;
    begin
        for (j = 0; j < 4; j = j + 1)
            if (be[j]) old[8*j +: 8] = d[8*j +: 8];
    end
endtask

task model_read(input integer u, output [31:0] r);
    integer w;
    begin
        which(i_Addr, base[u], w);
        case (w)
            1: r = {31'b0, m_Sip[u]};
            2: r = m_Cmp[u][31:0];
            3: r = m_Cmp[u][63:32];
            4: r = m_Time[u][31:0];
            5: r = m_Time[u][63:32];
            default: r = 32'b0;
        endcase
    end
endtask

reg [31:0] t_Half;
task model_clock(input integer u);
    reg tick;
    integer w;
    begin
        tick = (m_Div[u] == div[u] - 1);
        m_Div[u] = tick ? 0 : m_Div[u] + 1;
        w = 0;
        if (i_Write) which(i_Addr, base[u], w);
        if (w == 4)      begin t_Half = m_Time[u][31:0];  merge(t_Half, i_Wdata, i_Byte_Enable); m_Time[u][31:0]  = t_Half; end
        else if (w == 5) begin t_Half = m_Time[u][63:32]; merge(t_Half, i_Wdata, i_Byte_Enable); m_Time[u][63:32] = t_Half; end
        else if (tick)   m_Time[u] = m_Time[u] + 1;
        if (w == 2) begin t_Half = m_Cmp[u][31:0];  merge(t_Half, i_Wdata, i_Byte_Enable); m_Cmp[u][31:0]  = t_Half; end
        if (w == 3) begin t_Half = m_Cmp[u][63:32]; merge(t_Half, i_Wdata, i_Byte_Enable); m_Cmp[u][63:32] = t_Half; end
        if (w == 1 && i_Byte_Enable[0]) m_Sip[u] = i_Wdata[0];
    end
endtask

/* the model clocks on every edge after reset, like the hardware */
always @(posedge i_Clk) if (!i_Rst) begin model_clock(0); model_clock(1); end

reg [31:0] e_A, e_B;
integer    h_A, h_B;
task check_now;
    begin
        model_read(0, e_A); model_read(1, e_B);
        which(i_Addr, base[0], h_A); which(i_Addr, base[1], h_B);
        total = total + 1;
        if (o_Rdata !== e_A || a_Sel !== (h_A != 0) ||
            o_MTIP !== (m_Time[0] >= m_Cmp[0]) || o_MSIP !== m_Sip[0]) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("FAIL t=%0t addr=%h rdata %h/%h hit %b mtip %b/%b msip %b/%b time %h cmp %h",
                         $time, i_Addr, o_Rdata, e_A, a_Sel, o_MTIP, (m_Time[0] >= m_Cmp[0]),
                         o_MSIP, m_Sip[0], m_Time[0], m_Cmp[0]);
        end
        total = total + 1;
        if (b_Rdata !== e_B || b_Sel !== (h_B != 0) ||
            b_MTIP !== (m_Time[1] >= m_Cmp[1]) || b_MSIP !== m_Sip[1]) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("FAIL second instance t=%0t addr=%h rdata %h/%h time %h", $time, i_Addr, b_Rdata, e_B, m_Time[1]);
        end
    end
endtask

/* one bus cycle: set the bus, check, clock, update the model */
task bus(input [31:0] addr, input [31:0] data, input [3:0] be, input we);
    begin
        @(negedge i_Clk);
        i_Addr = addr; i_Wdata = data; i_Byte_Enable = be; i_Write = we;
        #1 check_now;
        @(posedge i_Clk);
        #1 check_now;
    end
endtask

initial begin
    base[0] = 32'h0200_0000; div[0] = 1;
    base[1] = 32'h1000_0000; div[1] = 3;
    for (k = 0; k < 2; k = k + 1) begin
        m_Time[k] = 0; m_Cmp[k] = {64{1'b1}}; m_Sip[k] = 0; m_Div[k] = 0;
    end
    #12 i_Rst = 1'b0;

    /* reset values */
    bus(32'h0200_BFF8, 0, 0, 0);
    bus(32'h0200_4000, 0, 0, 0);
    bus(32'h0200_4004, 0, 0, 0);
    bus(32'h0200_0000, 0, 0, 0);
    /* msip on and off, byte enable 0 must not change it */
    bus(32'h0200_0000, 1, 4'hF, 1); bus(32'h0200_0000, 0, 4'h2, 1); bus(32'h0200_0000, 0, 4'h1, 1);
    /* mtimecmp a few clocks ahead, MTIP rises */
    bus(32'h0200_4004, 0, 4'hF, 1); bus(32'h0200_4000, 32'd20, 4'hF, 1);
    for (k = 0; k < 20; k = k + 1) bus(32'h0200_BFF8, 0, 0, 0);
    /* move mtimecmp out, MTIP falls */
    bus(32'h0200_4000, 32'hFFFF_FFFF, 4'hF, 1);
    /* mtime across the 32-bit carry */
    bus(32'h0200_BFF8, 32'hFFFF_FFFC, 4'hF, 1); bus(32'h0200_BFFC, 32'h0000_0000, 4'hF, 1);
    for (k = 0; k < 8; k = k + 1) bus(32'h0200_BFFC, 0, 0, 0);
    /* byte writes into mtimecmp */
    bus(32'h0200_4000, 32'hAABBCCDD, 4'h5, 1); bus(32'h0200_4004, 32'h11223344, 4'hA, 1);
    /* other words in the window and outside it */
    bus(32'h0200_1000, 32'hFFFF_FFFF, 4'hF, 1); bus(32'h0200_C000, 32'h1, 4'hF, 1); bus(32'h01FF_FFFC, 32'h1, 4'hF, 1);
    /* second instance registers */
    bus(32'h1000_4000, 32'd30, 4'hF, 1); bus(32'h1000_4004, 0, 4'hF, 1);
    for (k = 0; k < 40; k = k + 1) bus(32'h1000_BFF8, 0, 0, 0);

    /* random bus cycles */
    for (n = 0; n < 6000; n = n + 1) begin
        case ($random & 7)
            0: i_Addr = 32'h0200_0000;
            1: i_Addr = 32'h0200_4000;
            2: i_Addr = 32'h0200_4004;
            3: i_Addr = 32'h0200_BFF8;
            4: i_Addr = 32'h0200_BFFC;
            5: i_Addr = 32'h1000_0000 + ({$random} % 32'hC000);
            6: i_Addr = 32'h0200_0000 + ({$random} % 32'hD000);
            default: i_Addr = $random;
        endcase
        /* keep mtimecmp close to mtime sometimes, so MTIP changes */
        bus(i_Addr, ((n % 5) == 0) ? (m_Time[0][31:0] + ($random & 15)) : $random, $random, (($random & 3) == 0));
    end

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
