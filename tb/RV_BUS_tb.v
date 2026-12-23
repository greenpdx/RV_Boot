// RV_BUS testbench, self-checking
// RV_BUS is built here with 8 KB code and data windows.
// A model of the decode and the SRAM wait state runs beside the block.
// Random addresses in and around the code and data SRAM windows, the
// timer and IRQ windows
// (inside, in the gap after them, just past them) and anywhere, random
// read, write and fetch strobes, a random IO hit flag and data. The model
// decodes the windows by subtracting the base, a different way from the
// bit compare in the block, and checks o_Timer_Sel and o_IRQ_Sel.
// i_Atomic, the flag of an LR, SC or AMO step, is random too: inside the
// SRAM it changes nothing, anywhere else the model expects the bus error
// and the select withheld in the same clock. Directed atomic cases cover
// both steps of an AMO to the data SRAM, to a device that answers and to
// the timer, the same accesses without the flag, and the select rule
// itself: a select never follows the access strobes. It also
// covers the same address held for two clocks (an SRAM read that
// completes) and the address moving in the middle of a wait.
// Code SRAM port 0: the request register. The model keeps what the block
// must have taken (m_Kind: 1 a read taken, 2 the macro has read, 3 a store
// taken) and checks o_Ready and the registered o_Code_Sel, o_Code_Write,
// o_Code_Addr, o_Code_Wdata and o_Code_BE in every clock: a read ends in
// its third clock, a store in its second, a store with no write strobe
// never raises o_Code_Write, a request that is
// withdrawn or moves starts again. Directed cases at the end count the
// clocks of a read, a write, back to back and withdrawn accesses, and a
// change of master in the middle.

module testbench();

reg         i_Clk = 1'b0;
reg         i_Rst = 1'b1;
reg  [31:0] i_Addr = 32'h0, i_Wdata = 32'h0;
reg  [3:0]  i_BE = 4'h0;
reg         i_Read = 1'b0, i_Write = 1'b0, i_Access_W = 1'b0;
reg         i_Atomic = 1'b0;
/* what clk1 drives on i_Atomic and i_IO_Hit: the directed cases set these */
reg         t_Atomic = 1'b0, t_Hit = 1'b0;
reg  [31:0] i_Code_Rdata = 32'h0, i_Data_Rdata = 32'h0, i_Timer_Rdata = 32'h0, i_IO_Rdata = 32'h0;
reg         i_IO_Hit = 1'b0;
reg         i_Master_Dbg = 1'b0, i_Master_Dma = 1'b0;
wire [31:0] o_Rdata;
wire [31:0] o_Code_Addr, o_Code_Wdata;
wire [3:0]  o_Code_BE;
integer     n_crd = 0, n_cwr = 0, n_cnw = 0, n_cmove = 0;
integer     n_atom = 0, n_atom_ok = 0, n_atom_io = 0;
wire        o_Ready, o_Code_Sel, o_Code_Write, o_Data_Sel, o_Data_Write, o_Timer_Sel, o_IO_Sel, o_Bus_Error;

integer errors = 0;
integer total  = 0;
integer n;
reg     hold, newa;
integer k;

/* one clock of a request, checked against the model; returns o_Ready */
task clk1(input [31:0] a, input rd, input wr, input aw, input [31:0] d, input [3:0] be, input [1:0] mst, output rdy);
    begin
        @(negedge i_Clk);
        i_Addr = a; i_Read = rd; i_Write = wr; i_Access_W = aw; i_Wdata = d; i_BE = be;
        i_Master_Dbg = mst[1]; i_Master_Dma = mst[0];
        i_Atomic = t_Atomic; i_IO_Hit = t_Hit; i_Timer_Rdata = 0; i_IO_Rdata = 0;
        check;
        rdy = o_Ready;
    end
endtask
task want(input cond, input [255:0] what);
    begin
        total = total + 1;
        if (!cond) begin errors = errors + 1; $display("FAIL directed: %0s", what); end
    end
endtask
reg rdy, w_seen;
integer clocks;
/* an access held until ready (or 8 clocks); o_Code_Write seen in a clock without ready is noted too */
task access(input [31:0] a, input rd, input wr, input aw, input [31:0] d, input [3:0] be, input [1:0] mst);
    begin
        clocks = 0; rdy = 1'b0; w_seen = 1'b0;
        while (!rdy && clocks < 8) begin
            clk1(a, rd, wr, aw, d, be, mst, rdy);
            clocks = clocks + 1;
            if (o_Code_Write) w_seen = 1'b1;
        end
    end
endtask

RV_BUS #(.P_CODE_BYTES(32'h2000), .P_DATA_BYTES(32'h2000)) dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Addr(i_Addr), .i_Wdata(i_Wdata), .i_BE(i_BE), .i_Read(i_Read), .i_Write(i_Write),
    .i_Access_W(i_Access_W), .i_Atomic(i_Atomic),
    .i_Code_Rdata(i_Code_Rdata), .i_Data_Rdata(i_Data_Rdata), .i_Timer_Rdata(i_Timer_Rdata),
    .i_IO_Rdata(i_IO_Rdata), .i_IO_Hit(i_IO_Hit),
    .i_Master_Dbg(i_Master_Dbg), .i_Master_Dma(i_Master_Dma),
    .o_Rdata(o_Rdata), .o_Ready(o_Ready), .o_Code_Sel(o_Code_Sel), .o_Code_Write(o_Code_Write),
    .o_Code_Addr(o_Code_Addr), .o_Code_Wdata(o_Code_Wdata), .o_Code_BE(o_Code_BE),
    .o_Data_Sel(o_Data_Sel), .o_Data_Write(o_Data_Write),
    .o_Timer_Sel(o_Timer_Sel), .o_IO_Sel(o_IO_Sel), .o_Bus_Error(o_Bus_Error)
);

always #5 i_Clk = ~i_Clk;

/* ---------- model ---------- */
reg        m_Wait;
reg [31:0] m_Addr;
reg        ram, cod, dat, tmr, irq, io, e_Ready, e_Err;
/* e_Atom_Blk is what the selects follow, while the error follows e_Atom */
reg        e_Atom, e_Atom_Blk;
reg [31:0] e_Rdata;

/* code SRAM request register: what the block must hold */
integer    m_Kind;                  /* 0 nothing, 1 read taken, 2 macro has read, 3 store taken */
reg        m_Wr, m_Same, m_CR, m_CW;
reg [31:0] m_CAddr, m_CWdata;
reg [3:0]  m_CBE;
reg [1:0]  m_CMaster;

always @(posedge i_Clk) if (!i_Rst) begin
    ram = (i_Addr >= 32'h1_0000 && i_Addr - 32'h1_0000 < 32'h2000);
    if (i_Read && ram && !(m_Wait && m_Addr == i_Addr)) m_Wait = 1'b1; else m_Wait = 1'b0;
    m_Addr = i_Addr;
    /* the code SRAM request of the clock that ends here */
    m_CR   = (i_Addr < 32'h2000) && i_Read;
    m_CW   = (i_Addr < 32'h2000) && i_Access_W && !i_Read;
    m_Same = (m_CAddr == i_Addr) && (m_CMaster == {i_Master_Dbg, i_Master_Dma});
    if ((m_Kind == 1 || m_Kind == 3) && !(m_Same && ((m_Kind == 1) ? m_CR : m_CW))) n_cmove = n_cmove + 1;
    if (m_CR && m_Kind == 1 && m_Same)      m_Kind = 2;
    else if (m_CR && m_Kind == 2 && m_Same) begin m_Kind = 0; n_crd = n_crd + 1; end
    else if (m_CW && m_Kind == 3 && m_Same) begin m_Kind = 0; if (m_Wr) n_cwr = n_cwr + 1; else n_cnw = n_cnw + 1; end
    else if (m_CR || m_CW) begin
        m_Kind = m_CR ? 1 : 3;  m_Wr = m_CW && i_Write;
        m_CAddr = i_Addr;  m_CWdata = i_Wdata;  m_CBE = i_BE;  m_CMaster = {i_Master_Dbg, i_Master_Dma};
    end
    else m_Kind = 0;
end

task check;
    begin
        #1;
        cod = (i_Addr < 32'h2000);
        dat = (i_Addr >= 32'h1_0000) && (i_Addr - 32'h1_0000 < 32'h2000);
        ram = cod || dat;
        tmr = (i_Addr >= 32'h0200_0000) && (i_Addr - 32'h0200_0000 < 32'hC000);
        irq = 1'b0;   /* 0x0C00_0000 is no window now, it faults */
        io  = (i_Addr >= 32'h1000_0000) && (i_Addr - 32'h1000_0000 < 32'h1_0000);
        m_Same  = (m_CAddr == i_Addr) && (m_CMaster == {i_Master_Dbg, i_Master_Dma});
        e_Ready = (cod && i_Read) ? (m_Kind == 2 && m_Same) :
                  (cod && i_Access_W) ? (m_Kind == 3 && m_Same) :
                  (i_Read && dat) ? (m_Wait && m_Addr == i_Addr) : 1'b1;
        e_Rdata = cod ? i_Code_Rdata : dat ? i_Data_Rdata : (i_Timer_Rdata | i_IO_Rdata);
        /* an atomic is a read modify write of one word: the SRAM takes it,
           anywhere else is refused, with the select withheld in the same clock */
        e_Atom_Blk = i_Atomic && !ram;
        e_Atom = e_Atom_Blk && (i_Read || i_Access_W);
        e_Err = ((i_Read || i_Access_W) && !(ram || tmr || irq || (io && i_IO_Hit))) || e_Atom;
        if (i_Atomic && (i_Read || i_Access_W)) begin
            if (ram) n_atom_ok = n_atom_ok + 1; else n_atom = n_atom + 1;
            if (io)  n_atom_io = n_atom_io + 1;
        end
        total = total + 1;
        if (o_Ready !== e_Ready || o_Rdata !== e_Rdata || o_Bus_Error !== e_Err ||
            o_Code_Sel !== (m_Kind == 1 || (m_Kind == 3 && m_Wr)) ||
            o_Code_Write !== (m_Kind == 3 && m_Wr) ||
            (o_Code_Sel && (o_Code_Addr[12:2] !== m_CAddr[12:2] || o_Code_Addr[31:13] !== 19'b0)) ||
            (o_Code_Write && (o_Code_Wdata !== m_CWdata || o_Code_BE !== m_CBE)) ||
            o_Data_Sel !== (dat && (i_Read || i_Write)) || o_Data_Write !== (dat && i_Write) ||
            o_Timer_Sel !== (tmr && !e_Atom_Blk) || o_IO_Sel !== (io && !e_Atom_Blk)) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("FAIL t=%0t addr=%h rd=%b wr=%b aw=%b ready %b/%b err %b/%b rdata %h/%h code sel %b wr %b kind %0d",
                         $time, i_Addr, i_Read, i_Write, i_Access_W, o_Ready, e_Ready,
                         o_Bus_Error, e_Err, o_Rdata, e_Rdata, o_Code_Sel, o_Code_Write, m_Kind);
        end
    end
endtask

initial begin
    m_Wait = 0; m_Addr = 0; m_Kind = 0; m_Wr = 0; m_CAddr = 0; m_CWdata = 0; m_CBE = 0; m_CMaster = 0;
    #12 i_Rst = 1'b0;
    for (n = 0; n < 100000; n = n + 1) begin
        @(negedge i_Clk);
        newa = (($random & 3) == 0);
        if (newa) begin                             /* new address about one clock in four, else keep it */
            case ($random & 3)
                0:       i_Addr = {$random} % 32'h2400;
                1:       i_Addr = 32'h0000_FC00 + {$random} % 32'h2800;
                2:       i_Addr = ($random & 3) == 0 ? 32'h1000_0000 + ($random & 32'h1FFFF) : ($random & 3) == 0 ? 32'h1000_3F00 + ($random & 32'h11FF) : ($random & 1) ? 32'h0200_0000 + ($random & 32'hFFFF) : 32'h0C00_0000 + ($random & 31);
                default: i_Addr = ($random & 1) ? $random : (($random & 1) ? 32'h01FF_FFF0 + ($random & 15) : 32'h0201_0000 + ($random & 15));
            endcase
        end
        hold = (($random & 3) != 0) && !newa;       /* the same request for another clock */
        if (!hold) begin
            i_Read = (($random & 3) != 0); i_Write = (($random & 3) == 0);
            i_Access_W = i_Write | (($random & 7) == 0);
            if (($random & 3) == 0) i_Read = 1'b0;      /* a store alone, as the masters send it */
            if (($random & 15) == 0) i_Write = 1'b1;    /* a write strobe with no store check: never written */
            i_Wdata = $random; i_BE = $random;
            i_Atomic = (($random & 7) == 0);   /* a step of an LR, SC or AMO */
        end
        i_Code_Rdata = $random; i_Data_Rdata = $random;
        i_Timer_Rdata = 0; i_IO_Rdata = 0;
        i_IO_Hit = 0;
        if (!hold || (($random & 15) == 0)) begin   /* the master changes with the request, now and then in the middle */
            i_Master_Dbg = (($random & 3) == 0);
            i_Master_Dma = (($random & 3) == 0);
        end
        // a device drives read data only when selected, as the real ones do
        tmr = (i_Addr >= 32'h0200_0000) && (i_Addr - 32'h0200_0000 < 32'hC000);
        irq = 1'b0;   /* 0x0C00_0000 is no window now, it faults */
        if (tmr) i_Timer_Rdata = $random;
        // an IO hit outside the IO region must not count
        if (!(i_Addr < 32'h2000) && !(i_Addr >= 32'h1_0000 && i_Addr - 32'h1_0000 < 32'h2000) && !tmr && !irq && ($random & 1)) begin i_IO_Hit = 1; i_IO_Rdata = $random; end
        check;
    end
    /* ---------- directed: the code SRAM request register ---------- */
    clk1(32'h1000_0000, 0, 0, 0, 0, 0, 0, rdy);    /* idle */
    access(32'h0000_0100, 1, 0, 0, 0, 0, 2'b00);
    want(clocks == 3, "core read of the code SRAM takes 3 clocks");
    access(32'h0000_0104, 0, 1, 1, 32'hA5A5_0001, 4'hF, 2'b00);
    want(clocks == 2 && o_Code_Write && o_Code_Wdata == 32'hA5A5_0001 && o_Code_Addr == 32'h104 && o_Code_BE == 4'hF,
           "core write takes 2 clocks, the macro write is in the ready clock");
    access(32'h0000_0104, 0, 1, 1, 32'hA5A5_0002, 4'h3, 2'b00);
    want(clocks == 2 && o_Code_Write && o_Code_Wdata == 32'hA5A5_0002 && o_Code_BE == 4'h3,
           "a second write to the same word, back to back, is taken as a new one");
    access(32'h0000_0104, 1, 0, 0, 0, 0, 2'b00);
    want(clocks == 3, "read right after the write of the same word takes 3 clocks");
    access(32'h0000_0108, 1, 0, 0, 0, 0, 2'b00);
    want(clocks == 3, "back to back read takes 3 clocks");
    access(32'h0000_0400, 0, 1, 1, 32'h1111_2222, 4'hF, 2'b01);
    want(clocks == 2 && o_Code_Write, "DMA write takes 2 clocks");
    access(32'h0000_0400, 1, 0, 0, 0, 0, 2'b01);
    want(clocks == 3, "DMA read takes 3 clocks");
    access(32'h0000_0404, 0, 1, 1, 32'h3333_4444, 4'h1, 2'b10);
    want(clocks == 2 && o_Code_Write, "debugger write takes 2 clocks");
    access(32'h0000_0404, 1, 0, 0, 0, 0, 2'b10);
    want(clocks == 3, "debugger read takes 3 clocks");
    /* a store the core gave up (trap, failed SC): no write strobe, waits one clock, no macro write */
    access(32'h0000_0500, 0, 0, 1, 32'h5555_6666, 4'hF, 2'b00);
    want(clocks == 2 && !w_seen, "store check with no write strobe: 2 clocks, no macro write");
    clk1(32'h1000_0000, 0, 0, 0, 0, 0, 0, rdy);
    want(!o_Code_Sel && !o_Code_Write, "and none in the clock after");
    /* a read withdrawn after 1 and after 2 clocks, then another one */
    clk1(32'h0000_0600, 1, 0, 0, 0, 0, 0, rdy);  want(!rdy, "read clock 1 not ready");
    clk1(32'h1000_0000, 0, 0, 0, 0, 0, 0, rdy);
    access(32'h0000_0604, 1, 0, 0, 0, 0, 2'b00);
    want(clocks == 3 && o_Code_Addr == 32'h604, "read after a read withdrawn in clock 1 takes its own 3 clocks");
    clk1(32'h0000_0600, 1, 0, 0, 0, 0, 0, rdy);
    clk1(32'h0000_0600, 1, 0, 0, 0, 0, 0, rdy);  want(!rdy, "read clock 2 not ready");
    access(32'h0000_0608, 1, 0, 0, 0, 0, 2'b00);
    want(clocks == 3 && o_Code_Addr == 32'h608, "the address moves in clock 3 of a read: the new one takes 3 clocks");
    /* a write whose master is put aside after clock 1 (the debugger takes the bus) */
    clk1(32'h0000_0700, 0, 1, 1, 32'h7777_0001, 4'hF, 2'b01, rdy);  want(!rdy, "DMA write clock 1 not ready");
    clk1(32'h0000_0700, 0, 1, 1, 32'h7777_0002, 4'hF, 2'b10, rdy);
    want(!rdy && o_Code_Write && o_Code_Wdata == 32'h7777_0001,
           "the debugger at the same address gets no ready from the DMA request; the DMA write taken is done");
    clk1(32'h0000_0700, 0, 1, 1, 32'h7777_0002, 4'hF, 2'b10, rdy);
    want(rdy && o_Code_Write && o_Code_Wdata == 32'h7777_0002, "the debugger write ends in its own second clock");
    access(32'h0000_0700, 0, 1, 1, 32'h7777_0001, 4'hF, 2'b01);
    want(clocks == 2 && o_Code_Wdata == 32'h7777_0001, "the DMA comes back and its write is done again, 2 clocks");
    clk1(32'h1000_0000, 0, 0, 0, 0, 0, 0, rdy);
    /* ---------- directed: atomics ---------- */
    /* step 0 of an AMO is a read with the store check, step 1 the write */
    t_Atomic = 1'b1;
    access(32'h0001_0040, 1, 0, 1, 0, 4'hF, 2'b00);
    want(!o_Bus_Error && o_Data_Sel, "an atomic read of the data SRAM is taken, macro selected");
    want(clocks == 2, "and it waits the one clock a data SRAM read waits");
    access(32'h0001_0040, 0, 1, 1, 32'h0000_0001, 4'hF, 2'b00);
    want(!o_Bus_Error && o_Data_Sel && o_Data_Write, "the write step of the same word is taken");
    access(32'h0000_0100, 1, 0, 1, 0, 4'hF, 2'b00);
    want(!o_Bus_Error, "an atomic read of the code SRAM is taken");
    /* a device that answers: the only thing refusing it is the atomic flag, and
       the select it reads its register with is withheld in the same clock */
    t_Hit = 1'b1;
    clk1(32'h1000_5000, 1, 0, 1, 0, 4'hF, 2'b00, rdy);
    want(o_Bus_Error && !o_IO_Sel, "an atomic read of a device: error, and no device select");
    clk1(32'h1000_5000, 0, 1, 1, 32'h1234_5678, 4'hF, 2'b00, rdy);
    want(o_Bus_Error && !o_IO_Sel, "the write step of a device atomic: error, and no select");
    t_Atomic = 1'b0;
    clk1(32'h1000_5000, 1, 0, 0, 0, 4'hF, 2'b00, rdy);
    want(!o_Bus_Error && o_IO_Sel, "the same read without the flag is taken, device selected");
    t_Atomic = 1'b1;
    clk1(32'h0200_0004, 1, 0, 1, 0, 4'hF, 2'b00, rdy);
    want(o_Bus_Error && !o_Timer_Sel, "an atomic read of the timer: error, and no timer select");
    t_Atomic = 1'b0;
    clk1(32'h0200_0004, 1, 0, 0, 0, 4'hF, 2'b00, rdy);
    want(!o_Bus_Error && o_Timer_Sel, "the same timer read without the flag is taken");
    t_Hit = 1'b0;
    t_Atomic = 1'b1;
    clk1(32'h4000_0000, 1, 0, 1, 0, 4'hF, 2'b00, rdy);
    want(o_Bus_Error, "an atomic to an address in no window is an error");
    t_Atomic = 1'b0;
    /* a select follows the address and the atomic flag, never the access
       strobes: with no read and no store check in flight a closed region
       still reads as closed, and an open one as open */
    t_Hit = 1'b1;
    clk1(32'h1000_5000, 0, 0, 0, 0, 4'h0, 2'b00, rdy);
    want(o_IO_Sel && !o_Bus_Error, "an open device is selected with no access in flight");
    t_Atomic = 1'b1;
    clk1(32'h1000_5000, 0, 0, 0, 0, 4'h0, 2'b00, rdy);
    want(!o_IO_Sel && !o_Bus_Error, "the atomic flag closes it with no access, and faults nothing");
    t_Atomic = 1'b0;
    /* the rule itself, rather than a case of it: with both access strobes
       unknown the two selects must still be known, which they cannot be if
       either one is a function of a strobe. Driven by hand, not through clk1,
       since the model cannot follow an unknown request. */
    @(negedge i_Clk);
    i_Addr = 32'h1000_5000; i_IO_Hit = 1'b1; i_Atomic = 1'b0;
    i_Master_Dbg = 1'b0; i_Master_Dma = 1'b0;
    i_Read = 1'bx; i_Write = 1'bx; i_Access_W = 1'bx;
    #1;
    total = total + 1;
    if (o_IO_Sel !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL directed: o_IO_Sel is %b while the access strobes are unknown", o_IO_Sel);
    end
    i_Addr = 32'h0200_0004; i_IO_Hit = 1'b0;
    #1;
    total = total + 1;
    if (o_Timer_Sel !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL directed: o_Timer_Sel is %b while the access strobes are unknown", o_Timer_Sel);
    end
    i_Read = 1'b0; i_Write = 1'b0; i_Access_W = 1'b0;
    t_Hit = 1'b0;
    clk1(32'h1000_0000, 0, 0, 0, 0, 0, 0, rdy);
    $display("  atomics: %0d refused outside the SRAM, %0d taken inside it, %0d in the IO window",
             n_atom, n_atom_ok, n_atom_io);
    total = total + 1;
    if (n_atom < 100 || n_atom_ok < 100 || n_atom_io < 100) begin
        errors = errors + 1;
        $display("FAIL too few atomic cases: %0d %0d %0d", n_atom, n_atom_ok, n_atom_io);
    end
    $display("  code SRAM port 0: %0d reads, %0d writes, %0d store checks with no write done, %0d requests moved or withdrawn",
             n_crd, n_cwr, n_cnw, n_cmove);
    total = total + 1;
    if (n_crd < 300 || n_cwr < 250 || n_cnw < 80 || n_cmove < 300) begin
        errors = errors + 1;
        $display("FAIL too few code SRAM cases");
    end
    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
