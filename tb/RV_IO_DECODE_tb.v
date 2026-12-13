// RV_IO_DECODE testbench, self-checking
// Every one of the 65536 offsets with the region selected and not, on
// the default sizes and on a second instance with other sizes (0, 1,
// 4095, 4096 and some between). Checks each select line in both forms,
// o_Hit against the size of the slot, the external port for slots 8 to
// 15 and the read data mux. A third instance has a 12 byte device in
// slot 5 (P_SIZE5 12): 0x5000 to 0x500B hit, the rest of the slot faults.

module testbench();

reg         i_IO_Sel = 1'b0, i_Ext_Hit = 1'b0;
reg  [15:0] i_Addr = 16'h0;
wire [7:0]  a_Sel, b_Sel;
wire        a0, a1, a2, a3, a4, a5, a6, a7, a_Ext, a_Hit, b_Ext, b_Hit;
wire [31:0] a_Rdata, b_Rdata, c_Rdata;
wire [7:0]  c_Sel;
wire        c5, c_Ext, c_Hit;
integer     errors = 0, total = 0, n, k, sel, slot, off;
integer     size_a [0:7];
integer     size_b [0:7];
reg  [31:0] exp_r;
reg         exp_hit;

RV_IO_DECODE dut_a (
    .i_IO_Sel(i_IO_Sel), .i_Addr(i_Addr),
    .i_Rdata0(32'h1000_0000), .i_Rdata1(32'h1000_0011), .i_Rdata2(32'h1000_0022), .i_Rdata3(32'h1000_0033),
    .i_Rdata4(32'h1000_0044), .i_Rdata5(32'h1000_0055), .i_Rdata6(32'h1000_0066), .i_Rdata7(32'h1000_0077),
    .i_Ext_Rdata(32'hE000_00EE), .i_Ext_Hit(i_Ext_Hit),
    .o_Dev_Sel(a_Sel), .o_Dev_Sel0(a0), .o_Dev_Sel1(a1), .o_Dev_Sel2(a2), .o_Dev_Sel3(a3),
    .o_Dev_Sel4(a4), .o_Dev_Sel5(a5), .o_Dev_Sel6(a6), .o_Dev_Sel7(a7),
    .o_Ext_Sel(a_Ext), .o_Rdata(a_Rdata), .o_Hit(a_Hit)
);

RV_IO_DECODE #(.P_SIZE0(13'd0), .P_SIZE1(13'd1), .P_SIZE2(13'd4095), .P_SIZE3(13'd4096),
               .P_SIZE4(13'd4), .P_SIZE5(13'd2048), .P_SIZE6(13'd100), .P_SIZE7(13'd3)) dut_b (
    .i_IO_Sel(i_IO_Sel), .i_Addr(i_Addr),
    .i_Rdata0(32'h1000_0000), .i_Rdata1(32'h1000_0011), .i_Rdata2(32'h1000_0022), .i_Rdata3(32'h1000_0033),
    .i_Rdata4(32'h1000_0044), .i_Rdata5(32'h1000_0055), .i_Rdata6(32'h1000_0066), .i_Rdata7(32'h1000_0077),
    .i_Ext_Rdata(32'hE000_00EE), .i_Ext_Hit(i_Ext_Hit),
    .o_Dev_Sel(b_Sel), .o_Dev_Sel0(), .o_Dev_Sel1(), .o_Dev_Sel2(), .o_Dev_Sel3(),
    .o_Dev_Sel4(), .o_Dev_Sel5(), .o_Dev_Sel6(), .o_Dev_Sel7(),
    .o_Ext_Sel(b_Ext), .o_Rdata(b_Rdata), .o_Hit(b_Hit)
);

// the default sizes with a 12 byte device in slot 5 (0x1000_5000)
RV_IO_DECODE #(.P_SIZE5(13'd12)) dut_c (
    .i_IO_Sel(i_IO_Sel), .i_Addr(i_Addr),
    .i_Rdata0(32'h1000_0000), .i_Rdata1(32'h1000_0011), .i_Rdata2(32'h1000_0022), .i_Rdata3(32'h1000_0033),
    .i_Rdata4(32'h1000_0044), .i_Rdata5(32'h1000_0055), .i_Rdata6(32'h1000_0066), .i_Rdata7(32'h1000_0077),
    .i_Ext_Rdata(32'hE000_00EE), .i_Ext_Hit(i_Ext_Hit),
    .o_Dev_Sel(c_Sel), .o_Dev_Sel0(), .o_Dev_Sel1(), .o_Dev_Sel2(), .o_Dev_Sel3(),
    .o_Dev_Sel4(), .o_Dev_Sel5(c5), .o_Dev_Sel6(), .o_Dev_Sel7(),
    .o_Ext_Sel(c_Ext), .o_Rdata(c_Rdata), .o_Hit(c_Hit)
);

task chk(input ok, input [8*24-1:0] what);
    begin
        total = total + 1;
        if (!ok) begin
            errors = errors + 1;
            if (errors <= 20) $display("ERROR %0s sel %0d addr %h ext %0d", what, i_IO_Sel, i_Addr, i_Ext_Hit);
        end
    end
endtask

initial begin
    size_a[0] = 40; size_a[1] = 16; size_a[2] = 16; size_a[3] = 16; size_a[4] = 60;
    size_a[5] = 0;  size_a[6] = 0;  size_a[7] = 0;
    size_b[0] = 0;  size_b[1] = 1;  size_b[2] = 4095; size_b[3] = 4096; size_b[4] = 4;
    size_b[5] = 2048; size_b[6] = 100; size_b[7] = 3;
    for (sel = 0; sel < 2; sel = sel + 1) begin
        for (n = 0; n < 65536; n = n + 1) begin
            i_IO_Sel = sel; i_Addr = n; i_Ext_Hit = n[3] ^ n[7];
            slot = n >> 12; off = n & 4095;
            #1;
            exp_r = !sel ? 32'h0 : (slot < 8) ? (32'h1000_0000 + slot * 17) : 32'hE000_00EE;
            chk(a_Sel === ((sel && slot < 8) ? (8'h01 << slot) : 8'h00), "select bus");
            chk({a7, a6, a5, a4, a3, a2, a1, a0} === a_Sel, "select lines");
            chk(b_Sel === a_Sel, "select bus b");
            chk(a_Ext === (sel && slot >= 8) && b_Ext === a_Ext, "external select");
            chk(a_Rdata === exp_r && b_Rdata === exp_r, "read data");
            exp_hit = sel && ((slot < 8) ? (off < size_a[slot & 7]) : i_Ext_Hit);
            chk(a_Hit === exp_hit, "hit");
            exp_hit = sel && ((slot < 8) ? (off < size_b[slot & 7]) : i_Ext_Hit);
            chk(b_Hit === exp_hit, "hit b");
            // slot 5 with its 12 byte device, the rest as dut_a
            exp_hit = sel && ((slot == 5) ? (off < 12) : (slot < 8) ? (off < size_a[slot & 7]) : i_Ext_Hit);
            chk(c_Hit === exp_hit, "hit c");
            chk(c_Sel === a_Sel && c_Ext === a_Ext && c_Rdata === exp_r, "select and data c");
            chk(c5 === (sel && n >= 16'h5000 && n <= 16'h5FFF), "slot 5 select line");
        end
    end
    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
