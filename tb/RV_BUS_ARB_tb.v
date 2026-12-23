// RV_BUS_ARB testbench, self-checking
// 300000 random clocks with a core, a DMA and a debugger that ask at
// random, and a bus that answers ready or error at random. A small
// model of the rules runs beside the block.
//   The bus carries the signals of exactly the owner.
//   Core and DMA never change places in the middle of an access.
//   The lock keeps the bus with the core past the end of its access.
//   The debugger has the bus whenever it is active, the DMA then gets
//   no grant and the core no ready.
//   A master that does not own the bus sees no ready and no error.
//   o_Atomic carries the core's flag only while the core has the bus: the
//   DMA and the debugger never ask for an atomic, so it is low for them.
//   Neither side starves: each waiting master is served within a bound.

module testbench();

reg         i_Clk = 1'b0, i_Rst = 1'b1;
reg         c_reset = 0, c_read = 0, c_write = 0, c_accw = 0, c_accx = 0, c_ld = 0, c_lock = 0;
reg         c_atom = 0;
reg  [31:0] c_addr = 0, c_wd = 0, d_addr = 0, d_wd = 0, s_addr = 0, s_wd = 0;
reg  [3:0]  c_be = 0, d_be = 0, s_be = 0;
reg         d_req = 0, d_write = 0, s_active = 0, s_req = 0, s_write = 0, ready = 0, err = 0;
wire        c_ready, c_err, d_gnt, s_ready, s_err, o_Read, o_Write, o_AccW, o_AccX, o_Ld, own;
wire        o_Atom;
wire [31:0] o_Addr, o_Wd;
wire [3:0]  o_BE;
integer     errors = 0, total = 0, n, c_wait = 0, d_wait = 0, c_max = 0, d_max = 0;
integer     n_atom_c = 0, n_atom_x = 0;
reg         m_own = 1'b1, was_own, was_end, was_creq, was_dreq, was_lock, was_act;

always #5 i_Clk = ~i_Clk;

RV_BUS_ARB dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst),
    .i_C_Reset(c_reset), .i_C_Addr(c_addr), .i_C_Wdata(c_wd), .i_C_BE(c_be),
    .i_C_Read(c_read), .i_C_Write(c_write), .i_C_Access_W(c_accw), .i_C_Access_X(c_accx),
    .i_C_Atomic(c_atom), .o_Atomic(o_Atom),
    .i_C_Load_Done(c_ld), .i_C_Lock(c_lock), .o_C_Ready(c_ready), .o_C_Error(c_err),
    .i_D_Req(d_req), .i_D_Addr(d_addr), .i_D_Wdata(d_wd), .i_D_BE(d_be), .i_D_Write(d_write), .o_D_Gnt(d_gnt),
    .i_S_Active(s_active), .i_S_Req(s_req), .i_S_Addr(s_addr), .i_S_Wdata(s_wd), .i_S_BE(s_be),
    .i_S_Write(s_write), .o_S_Ready(s_ready), .o_S_Error(s_err),
    .i_Ready(ready), .i_Bus_Error(err),
    .o_Addr(o_Addr), .o_Wdata(o_Wd), .o_BE(o_BE), .o_Read(o_Read), .o_Write(o_Write),
    .o_Access_W(o_AccW), .o_Access_X(o_AccX), .o_Load_Done(o_Ld), .o_Dma_Own(own)
);

wire c_req = !c_reset && (c_read || c_write || c_accw);

task chk(input ok, input [8*40-1:0] what);
    begin
        total = total + 1;
        if (!ok) begin
            errors = errors + 1;
            if (errors <= 20) $display("ERROR %0s at clock %0d", what, n);
        end
    end
endtask

initial begin
    #12 i_Rst = 1'b0;
    #1 chk(own === 1'b1, "the DMA owns the bus after reset");
    for (n = 0; n < 300000; n = n + 1) begin
        @(negedge i_Clk);
        /* requests are held until served, as the real masters do */
        if (!c_req || c_ready || c_err || ($random & 63) == 0) begin
            c_read = 0; c_write = 0; c_accw = 0; c_accx = 0; c_lock = 0; c_ld = 0; c_atom = 0;
            case ($random & 7)
                0, 1: begin c_read = 1; c_accx = $random;
                             if (!c_accx) c_atom = (($random & 7) == 0); end /* LR */
                2:    begin c_accw = 1; c_write = $random;
                             c_atom = (($random & 3) == 0); end              /* SC or AMO write */
                3:    begin c_accw = 1; c_read = 1; c_lock = 1; c_atom = 1; end  /* AMO read */
                4:    c_read = 1;                                           /* prefetch */
                default: ;
            endcase
            c_addr = $random; c_wd = $random; c_be = $random;
        end
        if (c_read && !c_accx) c_ld = $random;
        if (!d_req || (d_gnt && (ready || err))) begin
            d_req = (($random & 3) != 0); d_write = $random; d_addr = $random; d_wd = $random; d_be = $random;
        end
        if (($random & 255) == 0) s_active = !s_active;
        if (s_active) begin
            c_read = 0; c_write = 0; c_accw = 0; c_accx = 0; c_lock = 0; c_ld = 0; c_atom = 0;   /* a halted core is idle */
        end
        s_req = $random; s_write = $random; s_addr = $random; s_wd = $random; s_be = $random;
        if (($random & 1023) == 0) c_reset = !c_reset;
        ready = $random; err = (($random & 7) == 0);
        #1;
        chk(own === m_own, "owner follows the rules");
        /* the bus shows the owner */
        if (s_active) begin
            chk(o_Addr === s_addr && o_Wd === s_wd && o_BE === s_be, "debugger address and data");
            chk(o_Read === (s_req && !s_write) && o_Write === (s_req && s_write) && o_AccW === (s_req && s_write) &&
                o_AccX === 1'b0, "debugger strobes");
            chk(o_Atom === 1'b0, "the debugger asks for no atomic");
            chk(o_Ld === (s_req && !s_write && ready), "debugger load done");
            chk(d_gnt === 1'b0 && c_ready === 1'b0 && c_err === 1'b0, "others wait for the debugger");
            chk(s_ready === (s_req && ready) && s_err === (s_req && err), "debugger ready and error");
        end
        else if (own) begin
            chk(o_Addr === d_addr && o_Wd === d_wd && o_BE === d_be, "DMA address and data");
            chk(o_Read === (d_req && !d_write) && o_Write === (d_req && d_write) && o_AccW === (d_req && d_write) &&
                o_AccX === 1'b0, "DMA strobes");
            chk(o_Atom === 1'b0, "the DMA asks for no atomic");
            if (c_atom) n_atom_x = n_atom_x + 1;
            chk(o_Ld === (d_req && !d_write && ready), "DMA load done");
            chk(d_gnt === 1'b1 && c_ready === 1'b0 && c_err === 1'b0, "DMA granted, core waits");
            chk(s_ready === 1'b0 && s_err === 1'b0, "debugger idle");
        end
        else begin
            chk(o_Addr === c_addr && o_Wd === c_wd && o_BE === c_be, "core address and data");
            chk(o_Read === c_read && o_Write === c_write && o_AccW === c_accw && o_AccX === c_accx, "core strobes");
            chk(o_Atom === c_atom, "the core's atomic flag reaches the bus");
            if (c_atom) n_atom_c = n_atom_c + 1;
            chk(o_Ld === c_ld, "core load done");
            chk(d_gnt === 1'b0 && c_ready === ready && c_err === err, "core has the bus, DMA waits");
        end
        /* waiting bounds, while the debugger is away and the lock is off */
        if (!s_active && !c_reset && c_req && own) c_wait = c_wait + 1; else c_wait = 0;
        if (!s_active && d_req && !own) d_wait = d_wait + 1; else d_wait = 0;
        if (c_wait > c_max) c_max = c_wait;
        if (d_wait > d_max) d_max = d_wait;
        /* model of the owner for the next clock */
        was_own = m_own; was_end = ready || err; was_creq = c_req; was_dreq = d_req; was_lock = c_lock; was_act = s_active;
        @(posedge i_Clk);
        if (was_own) begin
            if (was_creq && (!was_dreq || (!was_act && was_end))) m_own = 1'b0;
        end
        else begin
            if (was_dreq && (!was_creq || (was_end && !was_lock && !was_act))) m_own = 1'b1;
        end
    end
    chk(c_max > 0 && c_max < 200, "the core is never starved");
    chk(d_max > 0 && d_max < 400, "the DMA is never starved");
    chk(n_atom_c > 100 && n_atom_x > 100, "atomics were asked for with and without the bus");
    $display("atomics, %0d with the bus, %0d held off while the DMA had it", n_atom_c, n_atom_x);
    $display("longest waits, core %0d clocks, DMA %0d clocks", c_max, d_max);
    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
