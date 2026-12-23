// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_BUS
// Address decode, read data select, ready and bus error for the SoC.
//
//   P_CODE_BASE, P_CODE_BYTES  code SRAM, default 0x0000_0000, 2 KB
//   P_DATA_BASE, P_DATA_BYTES  data SRAM, default 0x0001_0000, 2 KB
//   P_TIMER_BASE               RV_TIMER, 48 KB window, default 0x0200_0000
//   P_IO_BASE                  IO region, 64 KB, default 0x1000_0000
// Each window is found by comparing the upper address bits, with no
// subtract, so each base must be a multiple of its size and the SRAM
// sizes must be powers of 2. The bus sends each target its select and
// the target takes only the low address bits. One o_IO_Sel covers the
// whole IO region, RV_IO_DECODE splits it and answers i_IO_Hit when a
// device owns the address, so a gap still gives a bus error.
//
// Data SRAM  An SRAM reads on the clock, so a data SRAM read waits one
//       clock. o_Ready is low for the first clock of the read and high on
//       the second, when the data for the same address is out.
//       r_Wait_Addr makes sure the data is for this address, a trap that
//       moves the address in between cannot pass old data on. Data SRAM
//       writes and every other target but the code SRAM answer in the
//       same clock.
//
// Code SRAM  Port 0 of the code SRAM gets its request from flip-flops
//       here (o_Code_Sel, o_Code_Write, o_Code_Addr, o_Code_Wdata,
//       o_Code_BE), so the path from the masters through the decode ends
//       at these flip-flops and not at the macro. That costs one clock:
//         read   clock 1  the request is taken into the flip-flops
//                clock 2  the macro reads
//                clock 3  o_Ready, the data is out
//         write  clock 1  the request is taken
//                clock 2  the macro writes at the end of it, o_Ready
//       So a write is in the macro at the end of the clock with o_Ready,
//       as before. A request is taken once: r_C_Master and r_C_Addr
//       say the flip-flops hold the request that is on the bus now. If
//       the master goes away or the address moves, o_Ready stays low and
//       whatever is on the bus then is taken as a new request; a write
//       already taken is still done, and done again when the same master
//       comes back with it (the same data to the same word).
//       The bus error is combinational, in the first clock of the access.
//       Every access checked as a store that is not a read (i_Access_W)
//       waits the one clock, with or without i_Write (an SC that fails),
//       so o_Ready never depends on i_Write. i_Write decides only if the
//       write flip-flop is set. i_Write low (the core traps) never sets
//       it. Nor does i_Write without i_Access_W, or with i_Read.
//
// Masters  i_Master_Dbg (the debugger system bus) and i_Master_Dma (the
//       DMA) say who drives the bus, so a code SRAM request taken for one
//       master is not answered to another.
//
// Atomics  i_Atomic is high for both steps of an LR, an SC or an AMO, from
//       RVP_MEM through RV_BUS_ARB, which passes it only while the core has
//       the bus. An atomic is a read modify write of one word and only the
//       code and data SRAM hold the word still between the two steps, the
//       core keeping its turn in between (RV_BUS_ARB i_C_Lock). An atomic to
//       any other region is a bus error and that region is not selected:
//       withholding o_Ready alone would not do, because a device answers a
//       read on its select, so the read of step 0 would still take a byte
//       from the SPI DATA register while the core took the fault.
//
// Selects  o_Timer_Sel and o_IO_Sel come from the address and i_Atomic only,
//       never from i_Read or i_Access_W. Those two carry the interrupt out
//       of RVP_MEM i_No_Access, and the read data of a device follows its
//       select, so a select that waited on them would run the interrupt
//       through the decode, the device and the read mux and back into the
//       core in one clock. i_Atomic may gate one because it comes from the
//       MEM stage flip-flops of RVP_MEM, free of the trap path.
//
// Read data  the SRAM that is hit, else the OR of the timer and IO
//       read data (only the hit one is not zero).
//
// Bus error, to RV_TRAP i_Bus_Error and so to an access fault trap
//   a read or a write that no target answers, or an atomic outside the
//   code and data SRAM. It uses i_Read and
//   i_Access_W, which never depend on the trap, so there is no loop.
//   i_Write (the real write enable, low when the store traps) gates the
//   SRAM writes.

module RV_BUS #(
    parameter [31:0] P_CODE_BASE  = 32'h0000_0000,
    parameter [31:0] P_CODE_BYTES = 32'h0000_0800,
    parameter [31:0] P_DATA_BASE  = 32'h0001_0000,
    parameter [31:0] P_DATA_BYTES = 32'h0000_0800,
    parameter [31:0] P_TIMER_BASE = 32'h0200_0000,
    parameter [31:0] P_IO_BASE    = 32'h1000_0000
) (
    input         i_Clk,
    input         i_Rst,
    input  [31:0] i_Addr,
    input  [31:0] i_Wdata,
    input  [3:0]  i_BE,
    input         i_Read,
    input         i_Write,
    input         i_Access_W,
    input         i_Atomic,
    input  [31:0] i_Code_Rdata,
    input  [31:0] i_Data_Rdata,
    input  [31:0] i_Timer_Rdata,
    input  [31:0] i_IO_Rdata,
    input         i_IO_Hit,
    input         i_Master_Dbg,     // the access is the debugger system bus
    input         i_Master_Dma,     // the access is the DMA
    output [31:0] o_Rdata,
    output        o_Ready,
    output        o_Code_Sel,
    output        o_Code_Write,
    output [31:0] o_Code_Addr,
    output [31:0] o_Code_Wdata,
    output [3:0]  o_Code_BE,
    output        o_Data_Sel,
    output        o_Data_Write,
    output        o_Timer_Sel,
    output        o_IO_Sel,
    output        o_Bus_Error
);
    wire [31:0] w_Code_Mask = ~(P_CODE_BYTES - 32'd1);
    wire [31:0] w_Data_Mask = ~(P_DATA_BYTES - 32'd1);
    wire        w_Code  = ((i_Addr & w_Code_Mask) == P_CODE_BASE);
    wire        w_Data  = ((i_Addr & w_Data_Mask) == P_DATA_BASE);
    wire        w_SRAM  = w_Code | w_Data;
    wire        w_Timer = (i_Addr[31:16] == P_TIMER_BASE[31:16]) && (i_Addr[15:14] != 2'b11);
    wire        w_IO    = (i_Addr[31:16] == P_IO_BASE[31:16]);
    wire        w_Any_Hit = w_SRAM | w_Timer | (w_IO & i_IO_Hit);
    wire        w_Acc     = i_Read | i_Access_W;

    /* ---------- atomics ---------- */
    /* LR, SC and AMO are a read modify write of one word. The SRAM blocks hold the
       word still for the two steps, the bus keeping the core's turn in between
       (RV_BUS_ARB i_C_Lock), but no other region does: a peripheral register sees
       the read of step 0, which for the SPI DATA register takes a byte away, and
       then a write of a value worked out from what it gave back. Only the code and
       data SRAM take an atomic; anywhere else is an error, and the select goes
       with it: refusing the access is no use on its own, because the device reads
       its register with the select, not with o_Ready, so the read of step 0 would
       still take the byte away while the core takes the fault. _Blk closes the
       region, _Err faults the access that asked for it; only the error takes
       w_Acc, so the selects never follow the access strobes. i_Atomic comes from
       the MEM stage flip-flops of RVP_MEM, so it is free of the trap path and may
       close a region. */
    wire        w_Atom_Blk = i_Atomic & ~w_SRAM;
    wire        w_Atom_Err = w_Atom_Blk & w_Acc;

    /* ---------- data SRAM wait state ---------- */
    reg        r_Wait;
    reg [31:0] r_Wait_Addr;
    wire       w_SRAM_Read = i_Read & w_Data;
    wire       w_SRAM_Done = r_Wait & (r_Wait_Addr == i_Addr);

    /* ---------- code SRAM request register ---------- */
    reg        r_C_Sel, r_C_Write;         /* to the macros this clock */
    localparam P_CA = $clog2(P_CODE_BYTES);      /* code SRAM address bits */
    reg [P_CA-1:0] r_C_Addr;
    reg [31:0] r_C_Wdata;
    reg [3:0]  r_C_BE;
    reg [1:0]  r_C_Master;                 /* who asked: debugger, DMA */
    reg        r_C_WWait;                  /* a store taken last clock, written or not */
    reg        r_C_Valid;                  /* the macro read last clock, its data is out */
    wire       w_C_Rd    = w_Code & i_Read;
    wire       w_C_Wr    = w_Code & i_Access_W & ~i_Read;              /* waits as a write */
    wire       w_C_Match = (r_C_Addr == i_Addr[P_CA-1:0]) && (r_C_Master == {i_Master_Dbg, i_Master_Dma});
    wire       w_C_RGo   = r_C_Sel & ~r_C_Write & w_C_Match;           /* the macro reads now */
    wire       w_C_RDone = r_C_Valid & w_C_Match;
    wire       w_C_WDone = r_C_WWait & w_C_Match;
    wire       w_C_RTake = w_C_Rd & ~w_C_RGo & ~w_C_RDone;
    wire       w_C_WTake = w_C_Wr & ~w_C_WDone;
    wire       w_C_Write = w_C_WTake & i_Write;                        /* a write that is allowed */

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_C_Sel    <= 1'b0;
            r_C_Write  <= 1'b0;
            r_C_Addr   <= {P_CA{1'b0}};
            r_C_Wdata  <= 32'b0;
            r_C_BE     <= 4'b0;
            r_C_Master <= 2'b0;
            r_C_WWait  <= 1'b0;
            r_C_Valid  <= 1'b0;
        end
        else begin
            r_C_Sel   <= w_C_RTake | w_C_Write;
            r_C_Write <= w_C_Write;
            r_C_WWait <= w_C_WTake;
            r_C_Valid <= w_C_Rd & w_C_RGo;
            if (w_C_RTake | w_C_WTake) begin
                r_C_Addr   <= i_Addr[P_CA-1:0];
                r_C_Wdata  <= i_Wdata;
                r_C_BE     <= i_BE;
                r_C_Master <= {i_Master_Dbg, i_Master_Dma};
            end
        end
    end

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Wait      <= 1'b0;
            r_Wait_Addr <= 32'b0;
        end
        else begin
            r_Wait      <= w_SRAM_Read & ~w_SRAM_Done;
            r_Wait_Addr <= i_Addr;
        end
    end

    assign o_Ready      = w_C_Rd ? w_C_RDone : w_C_Wr ? w_C_WDone : w_SRAM_Read ? w_SRAM_Done : 1'b1;
    assign o_Code_Sel   = r_C_Sel;
    assign o_Code_Write = r_C_Write;
    assign o_Code_Addr  = {{(32-P_CA){1'b0}}, r_C_Addr};
    assign o_Code_Wdata = r_C_Wdata;
    assign o_Code_BE    = r_C_BE;
    assign o_Data_Sel   = w_Data & (i_Read | i_Write);
    assign o_Data_Write = w_Data & i_Write;
    /* a select follows the address and i_Atomic only, never i_Read or
       i_Access_W: those carry the interrupt out of RVP_MEM i_No_Access, and a
       device's read data follows its select, so the whole round trip would
       come back into the core in one clock. The _Err term keeps w_Acc,
       because a fault needs something to fault. */
    assign o_Timer_Sel  = w_Timer & ~w_Atom_Blk;
    assign o_IO_Sel     = w_IO & ~w_Atom_Blk;
    assign o_Rdata      = w_Code ? i_Code_Rdata :
                          w_Data ? i_Data_Rdata :
                          (i_Timer_Rdata | i_IO_Rdata);
    assign o_Bus_Error  = (w_Acc & ~w_Any_Hit) | w_Atom_Err;

endmodule
