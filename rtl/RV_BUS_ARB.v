// RV_BUS_ARB
// Bus arbiter. Three masters share the one system bus that RV_BUS decodes.
//
//   Core      RV_CORE memory port. Asks whenever it reads, writes or
//             checks a store. Ignored while i_C_Reset is high.
//   DMA       RV_DMA master port, i_D_Req with address and data.
//   Debugger  system bus access of RVDB_DEBUG_MODULE. It has the bus for
//             as long as i_S_Active is high (the core is halted), so the
//             other two wait. The halted core asks for nothing.
//
// Core and DMA take turns. r_Dma_Own says who has the bus. The owner
// keeps it until its access ends, which is a clock with i_Ready or
// i_Bus_Error, then the other one gets it if it is asking. An owner that
// asks for nothing loses the bus to the other at once. After reset the
// DMA owns the bus, for the boot load.
//
// i_C_Lock (RV_CONTROL_FSM, the AMO read step) keeps the bus with the
// core past the end of that access, so the DMA can never write between
// the read and the write of an AMO.
//
// A master that does not own the bus sees no ready and no error and just
// waits. o_Load_Done is the read data taken strobe of the owner, devices
// that change on a read (UART and SPI DATA) use it.
//
// The core prefetch (a read at PC + 4 with no strobe) counts as a core
// access. If the DMA gets the bus in between, RV_BUS sees the address
// change and the fetch simply reads again.
//
// The debugger takes the bus in the clock i_S_Active rises, whatever the
// DMA is doing. A DMA access to the code SRAM that RV_BUS had taken into
// its request register in the clock before is still done by the macro (a
// write is written), but the DMA sees no ready: it asks again when it
// has the bus back and the access is done a second time.

module RV_BUS_ARB (
    input         i_Clk,
    input         i_Rst,
    input         i_C_Reset,
    input  [31:0] i_C_Addr,
    input  [31:0] i_C_Wdata,
    input  [3:0]  i_C_BE,
    input         i_C_Read,
    input         i_C_Write,
    input         i_C_Access_W,
    input         i_C_Access_X,
    input         i_C_Atomic,
    input         i_C_Load_Done,
    input         i_C_Lock,
    output        o_C_Ready,
    output        o_C_Error,
    input         i_D_Req,
    input  [31:0] i_D_Addr,
    input  [31:0] i_D_Wdata,
    input  [3:0]  i_D_BE,
    input         i_D_Write,
    output        o_D_Gnt,
    input         i_S_Active,
    input         i_S_Req,
    input  [31:0] i_S_Addr,
    input  [31:0] i_S_Wdata,
    input  [3:0]  i_S_BE,
    input         i_S_Write,
    output        o_S_Ready,
    output        o_S_Error,
    input         i_Ready,
    input         i_Bus_Error,
    output [31:0] o_Addr,
    output [31:0] o_Wdata,
    output [3:0]  o_BE,
    output        o_Read,
    output        o_Write,
    output        o_Access_W,
    output        o_Access_X,
    output        o_Atomic,
    output        o_Load_Done,
    output        o_Dma_Own
);
    reg  r_Dma_Own;

    wire w_C_Req   = ~i_C_Reset & (i_C_Read | i_C_Write | i_C_Access_W);
    wire w_Acc_End = i_Ready | i_Bus_Error;
    wire w_S       = i_S_Active & i_S_Req;
    wire w_D_Rd    = i_D_Req & ~i_D_Write;
    wire w_D_Wr    = i_D_Req &  i_D_Write;

    assign o_D_Gnt   = r_Dma_Own & ~i_S_Active;
    assign o_C_Ready = i_Ready     & ~r_Dma_Own & ~i_S_Active;
    assign o_C_Error = i_Bus_Error & ~r_Dma_Own & ~i_S_Active;
    assign o_S_Ready = w_S & i_Ready;
    assign o_S_Error = w_S & i_Bus_Error;
    assign o_Dma_Own = r_Dma_Own;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst)
            r_Dma_Own <= 1'b1;
        else if (r_Dma_Own) begin
            if (w_C_Req && (!i_D_Req || (o_D_Gnt && w_Acc_End)))
                r_Dma_Own <= 1'b0;
        end
        else begin
            if (i_D_Req && (!w_C_Req || (w_Acc_End && !i_C_Lock && !i_S_Active)))
                r_Dma_Own <= 1'b1;
        end
    end

    assign o_Addr      = i_S_Active ? i_S_Addr  : r_Dma_Own ? i_D_Addr  : i_C_Addr;
    assign o_Wdata     = i_S_Active ? i_S_Wdata : r_Dma_Own ? i_D_Wdata : i_C_Wdata;
    assign o_BE        = i_S_Active ? i_S_BE    : r_Dma_Own ? i_D_BE    : i_C_BE;
    assign o_Read      = i_S_Active ? (w_S & ~i_S_Write) : r_Dma_Own ? w_D_Rd : i_C_Read;
    assign o_Write     = i_S_Active ? (w_S &  i_S_Write) : r_Dma_Own ? w_D_Wr : i_C_Write;
    assign o_Access_W  = i_S_Active ? (w_S &  i_S_Write) : r_Dma_Own ? w_D_Wr : i_C_Access_W;
    assign o_Access_X  = i_S_Active ? 1'b0 : r_Dma_Own ? 1'b0 : i_C_Access_X;
    /* only the core has atomics: the DMA and the debugger never ask for one */
    assign o_Atomic    = i_S_Active ? 1'b0 : r_Dma_Own ? 1'b0 : i_C_Atomic;
    assign o_Load_Done = i_S_Active ? (w_S & ~i_S_Write & i_Ready) :
                         r_Dma_Own  ? (w_D_Rd & i_Ready) : i_C_Load_Done;
endmodule
