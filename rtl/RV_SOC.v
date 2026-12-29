// verilator lint_off SYNCASYNCNET
// verilator lint_off UNUSEDSIGNAL
// verilator lint_off PINCONNECTEMPTY
// RV_SOC
// The system on chip. Only wiring, every piece of logic is in a block.
//
//   RVP_CORE        the CPU, a 6-stage pipeline, RV32IMAB-style, Machine mode
//   RV_SPI_LOADER   boot: copies the program from the SPI flash into the code SRAM
//   RV_BUS_ARB      picks the bus master: core, DMA or debugger
//   RV_BUS          address decode, SRAM wait states, the request register
//                   of code SRAM port 0
//   RV_SRAM x2      2 KB code and 2 KB data (one SRAM macro each)
//   RV_DMA          2 channel DMA: memory, SPI flash and SPI port
//   RV_TIMER        mtime, mtimecmp, msip
//   RV_IRQ_CTRL     external interrupts
//   RV_WDT          watchdog, its bite resets the chip
//   RV_IO_DECODE    IO slots
//   RV_GPIO, RV_UART x2, RV_SPI
//   RVDB_JTAG_TAP, RVDB_DTM, RVDB_DEBUG_MODULE   JTAG debug
//
// Memory map
//   0x0000_0000  code SRAM, 2 KB, filled from the flash at boot. The only
//                place code can run.
//   0x0001_0000  data SRAM, 2 KB
//   0x0200_0000  RV_TIMER   msip +0x0, mtimecmp +0x4000, mtime +0xBFF8
//   0x1000_0000  IO, 16 slots of 4 KB (RV_IO_DECODE)
//                slot 0  0x1000_0000  RV_GPIO, 16 pins        IRQ line 0
//                slot 1  0x1000_1000  RV_UART, UART0          IRQ line 1
//                slot 2  0x1000_2000  RV_UART, UART1          IRQ line 2
//                slot 3  0x1000_3000  RV_SPI                  IRQ line 3
//                slot 4  0x1000_4000  RV_DMA registers        IRQ line 4
//                slot 5  empty
//                slot 6  0x1000_6000  RV_IRQ_CTRL, 16 bytes
//                slot 7  0x1000_7000  RV_WDT, 16 bytes         IRQ line 5
//                slots 8 to 15 go to the external IO port (none here) and fault
//   Core interrupts: MSI 3 and MTI 7 from RV_TIMER, MEI 11 from RV_IRQ_CTRL.
//
// Boot  RV_SPI_LOADER holds the core in reset, copies the first 2 KB of
// the SPI flash into the code SRAM (it owns code SRAM port 0 and the flash
// pins until it is done), then the core runs from 0x0000_0000. Only the
// reset pin loads again; a watchdog bite or a debugger reset (ndmreset)
// restarts the program already in the SRAM.
//
// Core  RVP_CORE fetches through port 1 of the code SRAM and does loads
// and stores over the bus. A code SRAM write by the DMA or the debugger
// makes the pipeline fetch again (i_Code_Snoop).
//
// Resets
//   w_Rst         i_Rst, ndmreset from the debug module or a watchdog bite:
//                 everything but the debug logic, the loader and the watchdog
//   w_Core_Reset  w_Rst or boot not done, the core only
//   w_JTAG_Rst    i_Rst or i_Debug_En low: the TAP, DTM and debug module
//
// Debug  JTAG comes in on i_TCK, i_TMS, i_TDI, o_TDO (RV_CHIP puts them
// on GPIO 12 to 15 when i_Debug_En is high). SNAP, 48 bits, read only
//   [31:0] PC  [35:32] state  [36] 1 (Machine mode)  [37] halted
//   [38] boot done  [39] core in reset  [47:40] 0
//
// Parameters, the defaults are for a 200 MHz clock
//   P_UART_DIV    1735   115200 baud
//   P_SPI_DIV     249    400 kHz SPI clock
//   P_TIMER_DIV   200    mtime counts at 1 MHz
//   P_FLASH_DIV   1      flash SCK at clock / 4, 50 MHz
//   P_BOOT_DELAY  200000 clocks before the boot load, 1 ms
//   P_DMA_TRIG_PIN 6     the GPIO input pin on the DMA burst trigger
//   P_DMA_CS_PIN   5     the GPIO output a DMA burst forces low (its CS)

module RV_SOC #(
    parameter [15:0] P_UART_DIV     = 16'd1735,
    parameter [15:0] P_SPI_DIV      = 16'd249,
    parameter [15:0] P_TIMER_DIV    = 16'd200,
    parameter [7:0]  P_FLASH_DIV    = 8'd1,
    parameter [19:0] P_BOOT_DELAY   = 20'd200000,
    parameter [3:0]  P_DMA_TRIG_PIN = 4'd6,    // GPIO in: the DMA burst trigger
    parameter [3:0]  P_DMA_CS_PIN   = 4'd5     // GPIO out the DMA forces low in a burst
) (
    input         i_Clk,
    input         i_Rst,
    input         i_Flash_MISO,
    output        o_Flash_SCK,
    output        o_Flash_CS_N,
    output        o_Flash_MOSI,
    output        o_Boot_Done,
    input  [15:0] i_GPIO_In,
    output [15:0] o_GPIO_Out,
    output [15:0] o_GPIO_OE,
    input         i_UART0_RX,
    input         i_UART0_CTS_N,
    output        o_UART0_TX,
    output        o_UART0_RTS_N,
    input         i_UART1_RX,
    input         i_UART1_CTS_N,
    output        o_UART1_TX,
    output        o_UART1_RTS_N,
    input         i_SPI_MISO,
    output        o_SPI_SCK,
    output        o_SPI_MOSI,
    input         i_Debug_En,
    input         i_TCK,
    input         i_TMS,
    input         i_TDI,
    output        o_TDO
);
    localparam [31:0] c_CODE_BYTES = 32'h0000_0800;   // 2 KB
    localparam [31:0] c_DATA_BYTES = 32'h0000_0800;   // 2 KB

    /* core memory port */
    wire [31:0] c_Addr, c_Wdata;
    wire [3:0]  c_BE;
    wire        c_Write, c_Read, c_Access_W, c_Access_X, c_Load_Done, c_Lock, c_Ready, c_Error;
    wire        c_Atomic, w_Atomic;                /* LR, SC, AMO: only the SRAM takes one */
    /* DMA master port */
    wire        d_Req, d_Write, d_Gnt;
    wire [31:0] d_Addr, d_Wdata;
    wire [3:0]  d_BE;
    /* the bus, after RV_BUS_ARB */
    wire [31:0] w_Addr, w_Wdata, w_Rdata;
    wire [3:0]  w_BE;
    wire        w_Write, w_Read, w_Ready, w_Access_W, w_Load_Done, w_Bus_Error;
    wire [31:0] w_IRQ_Hw;
    /* resets */
    wire        w_Ndm_Reset;
    wire        w_Wdt_Reset;  // RV_WDT bite, 16 clocks
    wire        w_Rst        = i_Rst | w_Ndm_Reset | w_Wdt_Reset;
    wire        w_Core_Reset = w_Rst | ~o_Boot_Done;
    wire        w_JTAG_Rst   = i_Rst | ~i_Debug_En;
    /* boot loader */
    wire        w_Ld_Sel;
    wire [31:0] w_Ld_Addr, w_Ld_Wdata;
    wire        w_Ld_SCK, w_Ld_CS_N, w_Ld_MOSI;
    wire        w_Dma_SCK, w_Dma_CS_N, w_Dma_MOSI;
    /* debug */
    wire [4:0]  w_IR;
    wire        w_Cap_DR, w_Sh_DR, w_Up_DR, w_Up_IR, w_TLR, w_DR_TDO;
    wire        w_DMI_Req, w_DMI_Ack;
    wire [6:0]  w_DMI_Addr;
    wire [31:0] w_DMI_Wdata, w_DMI_Rdata;
    wire [1:0]  w_DMI_Op, w_DMI_Resp;
    wire        w_Halt_Req, w_Resume_Req, w_Reg_Acc, w_Reg_Wr, w_Reg_Err, w_Halted;
    wire [15:0] w_Regno;
    wire [31:0] w_Reg_Wdata, w_Reg_Rdata;
    wire        w_SB_Req, w_SB_Write, w_SB_Ready, w_SB_Error;
    wire [31:0] w_SB_Addr, w_SB_Wdata;
    wire [3:0]  w_SB_BE;
    wire [31:0] w_Dbg_PC;
    wire [3:0]  w_Dbg_State;
    /* targets */
    wire [31:0] w_Code_Rdata, w_Data_Rdata, w_Timer_Rdata, w_IRQ_Rdata, w_IO_Rdata, w_DMA_Rdata;
    wire        w_Code_Sel, w_Code_Write, w_Data_Sel, w_Data_Write;
    wire [31:0] w_Code_Addr, w_Code_Wdata;      // code SRAM port 0 request, from flip-flops in RV_BUS
    wire [3:0]  w_Code_BE;
    wire        w_Timer_Sel, w_IRQ_Sel, w_IO_Sel, w_IO_Hit;
    wire        w_Sel_DMA, w_DMA_IRQ, w_SPI_Busy, w_Dma_Own, w_DMA_CS_Force;
    wire        w_WDT_IRQ, w_Sel_WDT;
    wire [31:0] w_WDT_Rdata;
    wire        w_MTIP, w_MSIP, w_MEIP;
    wire        w_Sel_GPIO, w_Sel_UART0, w_Sel_UART1, w_Sel_SPI;
    wire [31:0] w_GPIO_Rdata, w_UART0_Rdata, w_UART1_Rdata, w_SPI_Rdata;
    wire        w_GPIO_IRQ, w_UART0_IRQ, w_UART1_IRQ, w_SPI_IRQ;
    wire [31:0] w_GPIO_Out, w_GPIO_OE;

    assign w_IRQ_Hw = {20'b0, w_MEIP, 3'b0, w_MTIP, 3'b0, w_MSIP, 3'b0};

    /* ---------- boot ---------- */
    RV_SPI_LOADER #(.P_CODE_BYTES(c_CODE_BYTES), .P_DIV(P_FLASH_DIV), .P_DELAY(P_BOOT_DELAY)) u_loader (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_Flash_MISO(i_Flash_MISO), .o_Flash_SCK(w_Ld_SCK), .o_Flash_CS_N(w_Ld_CS_N), .o_Flash_MOSI(w_Ld_MOSI),
        .o_Sel(w_Ld_Sel), .o_Addr(w_Ld_Addr), .o_Wdata(w_Ld_Wdata), .o_Done(o_Boot_Done)
    );

    /* the flash pins: the loader until boot is done, then RV_DMA */
    assign o_Flash_SCK  = o_Boot_Done ? w_Dma_SCK  : w_Ld_SCK;
    assign o_Flash_CS_N = o_Boot_Done ? w_Dma_CS_N : w_Ld_CS_N;
    assign o_Flash_MOSI = o_Boot_Done ? w_Dma_MOSI : w_Ld_MOSI;

    /* ---------- core ---------- */
    wire [31:0] w_Fetch_Addr, w_Fetch_Data;
    wire        w_Fetch_En;
    /* a code SRAM write by the DMA or the debugger: the pipeline refetches.
       w_Code_Write is the registered write, high in the clock the macro
       writes, which is the last clock of that access. */
    wire        w_Code_Snoop = w_Code_Write & (w_Dma_Own | w_Halted);
    RVP_CORE #(.P_CODE_BYTES(c_CODE_BYTES)) u_core (
        .i_Clk(i_Clk), .i_Rst(w_Core_Reset),
        .o_Fetch_Addr(w_Fetch_Addr), .o_Fetch_En(w_Fetch_En),
        .i_Fetch_Ready(1'b1), .i_Fetch_Data(w_Fetch_Data), .i_Code_Snoop(w_Code_Snoop),
        .i_Mem_Read_Data(w_Rdata), .i_Mem_Ready(c_Ready), .i_Bus_Error(c_Error), .i_IRQ_Hw(w_IRQ_Hw),
        .o_Mem_Addr(c_Addr), .o_Mem_Write_Data(c_Wdata), .o_Byte_Enable(c_BE),
        .o_Mem_Write(c_Write), .o_Mem_Read(c_Read),
        .o_Access_W(c_Access_W), .o_Access_X(c_Access_X), .o_Load_Done(c_Load_Done), .o_Bus_Lock(c_Lock),
        .o_Atomic(c_Atomic),
        .i_Dbg_Halt_Req(w_Halt_Req), .i_Dbg_Resume_Req(w_Resume_Req), .i_Dbg_Regno(w_Regno),
        .i_Dbg_Access(w_Reg_Acc), .i_Dbg_Write(w_Reg_Wr), .i_Dbg_Wdata(w_Reg_Wdata),
        .o_Dbg_Rdata(w_Reg_Rdata), .o_Dbg_Err(w_Reg_Err), .o_Halted(w_Halted),
        .o_Dbg_PC(w_Dbg_PC), .o_Dbg_State(w_Dbg_State)
    );

    RV_BUS_ARB u_arb (
        .i_Clk(i_Clk), .i_Rst(w_Rst),
        .i_C_Reset(w_Core_Reset), .i_C_Addr(c_Addr), .i_C_Wdata(c_Wdata), .i_C_BE(c_BE),
        .i_C_Read(c_Read), .i_C_Write(c_Write), .i_C_Access_W(c_Access_W), .i_C_Access_X(c_Access_X),
        .i_C_Atomic(c_Atomic),
        .i_C_Load_Done(c_Load_Done), .i_C_Lock(c_Lock), .o_C_Ready(c_Ready), .o_C_Error(c_Error),
        .i_D_Req(d_Req), .i_D_Addr(d_Addr), .i_D_Wdata(d_Wdata), .i_D_BE(d_BE), .i_D_Write(d_Write),
        .o_D_Gnt(d_Gnt),
        .i_S_Active(w_Halted), .i_S_Req(w_SB_Req), .i_S_Addr(w_SB_Addr), .i_S_Wdata(w_SB_Wdata),
        .i_S_BE(w_SB_BE), .i_S_Write(w_SB_Write), .o_S_Ready(w_SB_Ready), .o_S_Error(w_SB_Error),
        .i_Ready(w_Ready), .i_Bus_Error(w_Bus_Error),
        .o_Addr(w_Addr), .o_Wdata(w_Wdata), .o_BE(w_BE), .o_Read(w_Read), .o_Write(w_Write),
        .o_Access_W(w_Access_W), .o_Access_X(), .o_Load_Done(w_Load_Done), .o_Dma_Own(w_Dma_Own),
        .o_Atomic(w_Atomic)
    );

    RV_BUS #(.P_CODE_BYTES(c_CODE_BYTES), .P_DATA_BYTES(c_DATA_BYTES)) u_bus (
        .i_Clk(i_Clk), .i_Rst(w_Rst), .i_Addr(w_Addr), .i_Wdata(w_Wdata), .i_BE(w_BE),
        .i_Read(w_Read), .i_Write(w_Write), .i_Access_W(w_Access_W), .i_Atomic(w_Atomic),
        .i_Code_Rdata(w_Code_Rdata), .i_Data_Rdata(w_Data_Rdata), .i_Timer_Rdata(w_Timer_Rdata),
        .i_IO_Rdata(w_IO_Rdata), .i_IO_Hit(w_IO_Hit),
        .i_Master_Dbg(w_Halted), .i_Master_Dma(w_Dma_Own & ~w_Halted),
        .o_Rdata(w_Rdata), .o_Ready(w_Ready),
        .o_Code_Sel(w_Code_Sel), .o_Code_Write(w_Code_Write),
        .o_Code_Addr(w_Code_Addr), .o_Code_Wdata(w_Code_Wdata), .o_Code_BE(w_Code_BE),
        .o_Data_Sel(w_Data_Sel), .o_Data_Write(w_Data_Write),
        .o_Timer_Sel(w_Timer_Sel), .o_IO_Sel(w_IO_Sel), .o_Bus_Error(w_Bus_Error)
    );

    RV_DMA #(.P_DIV(16'd0)) u_dma (
        .i_Clk(i_Clk), .i_Rst(w_Rst),
        .i_Sel(w_Sel_DMA), .i_Addr(w_Addr[7:0]), .i_Wdata(w_Wdata), .i_Write(w_Write), .o_Rdata(w_DMA_Rdata),
        .o_M_Req(d_Req), .o_M_Addr(d_Addr), .o_M_Write(d_Write), .o_M_Wdata(d_Wdata), .o_M_BE(d_BE),
        .i_M_Gnt(d_Gnt), .i_M_Ready(w_Ready), .i_M_Err(w_Bus_Error), .i_M_Rdata(w_Rdata),
        .i_Flash_MISO(i_Flash_MISO), .o_Flash_SCK(w_Dma_SCK), .o_Flash_CS_N(w_Dma_CS_N), .o_Flash_MOSI(w_Dma_MOSI),
        .i_Spi_Busy(w_SPI_Busy), .i_Trig(i_GPIO_In[P_DMA_TRIG_PIN]), .o_CS_Force(w_DMA_CS_Force),
        .o_IRQ(w_DMA_IRQ)
    );

    /* ---------- debug ---------- */
    RVDB_JTAG_TAP u_tap (
        .i_TCK(i_TCK), .i_Rst(w_JTAG_Rst), .i_TMS(i_TMS), .i_TDI(i_TDI), .i_DR_TDO(w_DR_TDO),
        .o_TDO(o_TDO), .o_TDO_En(), .o_IR(w_IR), .o_Capture_DR(w_Cap_DR), .o_Shift_DR(w_Sh_DR),
        .o_Update_DR(w_Up_DR), .o_Update_IR(w_Up_IR), .o_Test_Reset(w_TLR)
    );

    RVDB_DTM #(.P_SNAP(48)) u_dtm (
        .i_TCK(i_TCK), .i_TDI(i_TDI), .i_IR(w_IR), .i_Capture_DR(w_Cap_DR), .i_Shift_DR(w_Sh_DR),
        .i_Update_DR(w_Up_DR), .i_Update_IR(w_Up_IR), .i_Test_Reset(w_TLR), .o_DR_TDO(w_DR_TDO),
        .i_Clk(i_Clk), .i_Rst(w_JTAG_Rst),
        .o_DMI_Req(w_DMI_Req), .o_DMI_Addr(w_DMI_Addr), .o_DMI_Wdata(w_DMI_Wdata), .o_DMI_Op(w_DMI_Op),
        .i_DMI_Ack(w_DMI_Ack), .i_DMI_Rdata(w_DMI_Rdata), .i_DMI_Resp(w_DMI_Resp),
        .i_Snap({8'b0, w_Core_Reset, o_Boot_Done, w_Halted, 1'b1, w_Dbg_State, w_Dbg_PC})
    );

    RVDB_DEBUG_MODULE u_dm (
        .i_Clk(i_Clk), .i_Rst(w_JTAG_Rst),
        .i_DMI_Req(w_DMI_Req), .i_DMI_Addr(w_DMI_Addr), .i_DMI_Wdata(w_DMI_Wdata), .i_DMI_Op(w_DMI_Op),
        .o_DMI_Ack(w_DMI_Ack), .o_DMI_Rdata(w_DMI_Rdata), .o_DMI_Resp(w_DMI_Resp),
        .o_Halt_Req(w_Halt_Req), .o_Resume_Req(w_Resume_Req), .o_Regno(w_Regno),
        .o_Reg_Access(w_Reg_Acc), .o_Reg_Write(w_Reg_Wr), .o_Reg_Wdata(w_Reg_Wdata),
        .i_Reg_Rdata(w_Reg_Rdata), .i_Reg_Err(w_Reg_Err), .i_Halted(w_Halted),
        .i_Core_In_Reset(w_Core_Reset), .o_Ndm_Reset(w_Ndm_Reset),
        .o_SB_Req(w_SB_Req), .o_SB_Write(w_SB_Write), .o_SB_Addr(w_SB_Addr), .o_SB_Wdata(w_SB_Wdata),
        .o_SB_BE(w_SB_BE), .i_SB_Rdata(w_Rdata), .i_SB_Ready(w_SB_Ready), .i_SB_Err(w_SB_Error)
    );

    /* ---------- memory and devices ---------- */
    /* code SRAM port 0: the loader while it loads, then the bus */
    RV_SRAM u_code (
        .i_Clk(i_Clk),
        .i_Sel(o_Boot_Done ? w_Code_Sel : w_Ld_Sel),
        .i_Write(o_Boot_Done ? w_Code_Write : w_Ld_Sel),
        .i_Byte_Enable(o_Boot_Done ? w_Code_BE : 4'hF),
        .i_Addr(o_Boot_Done ? w_Code_Addr : w_Ld_Addr),
        .i_Wdata(o_Boot_Done ? w_Code_Wdata : w_Ld_Wdata),
        .o_Rdata(w_Code_Rdata),
        .i_Sel1(w_Fetch_En), .i_Addr1(w_Fetch_Addr), .o_Rdata1(w_Fetch_Data)
    );

    RV_SRAM u_data (
        .i_Clk(i_Clk), .i_Sel(w_Data_Sel), .i_Write(w_Data_Write), .i_Byte_Enable(w_BE),
        .i_Addr(w_Addr), .i_Wdata(w_Wdata), .o_Rdata(w_Data_Rdata),
        .i_Sel1(1'b0), .i_Addr1(32'b0), .o_Rdata1()
    );

    RV_TIMER #(.P_DIV(P_TIMER_DIV)) u_timer (
        .i_Clk(i_Clk), .i_Rst(w_Rst), .i_Sel(w_Timer_Sel), .i_Addr(w_Addr[15:0]), .i_Wdata(w_Wdata), .i_Byte_Enable(w_BE),
        .i_Write(w_Write), .o_Rdata(w_Timer_Rdata), .o_MTIP(w_MTIP), .o_MSIP(w_MSIP)
    );

    RV_IRQ_CTRL #(.P_LINES(16)) u_irq (
        .i_Clk(i_Clk), .i_Rst(w_Rst),
        .i_IRQ_Lines({26'b0, w_WDT_IRQ, w_DMA_IRQ, w_SPI_IRQ, w_UART1_IRQ, w_UART0_IRQ, w_GPIO_IRQ}),
        .i_Sel(w_IRQ_Sel), .i_Addr(w_Addr[3:0]), .i_Wdata(w_Wdata),
        .i_Byte_Enable(w_BE), .i_Write(w_Write), .o_Rdata(w_IRQ_Rdata), .o_MEIP(w_MEIP)
    );

    /* slot 4, RV_DMA; slot 5 empty; slot 6, RV_IRQ_CTRL, and slot 7, RV_WDT: 16 bytes each */
    RV_IO_DECODE #(.P_SIZE4(13'd64), .P_SIZE5(13'd0), .P_SIZE6(13'd16), .P_SIZE7(13'd16)) u_iodec (
        .i_IO_Sel(w_IO_Sel), .i_Addr(w_Addr[15:0]),
        .i_Rdata0(w_GPIO_Rdata), .i_Rdata1(w_UART0_Rdata), .i_Rdata2(w_UART1_Rdata), .i_Rdata3(w_SPI_Rdata),
        .i_Rdata4(w_DMA_Rdata), .i_Rdata5(32'b0), .i_Rdata6(w_IRQ_Rdata), .i_Rdata7(w_WDT_Rdata),
        .i_Ext_Rdata(32'b0), .i_Ext_Hit(1'b0),
        .o_Dev_Sel(),
        .o_Dev_Sel0(w_Sel_GPIO), .o_Dev_Sel1(w_Sel_UART0), .o_Dev_Sel2(w_Sel_UART1), .o_Dev_Sel3(w_Sel_SPI),
        .o_Dev_Sel4(w_Sel_DMA), .o_Dev_Sel5(), .o_Dev_Sel6(w_IRQ_Sel), .o_Dev_Sel7(w_Sel_WDT),
        .o_Ext_Sel(), .o_Rdata(w_IO_Rdata), .o_Hit(w_IO_Hit)
    );

    /* slot 7, the watchdog. Reset by the reset pin only (i_Rst), not by
       its own bite or ndmreset, so CTRL.BIT tells the restarted chip why. */
    RV_WDT u_wdt (
        .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Sel(w_Sel_WDT), .i_Addr(w_Addr[3:0]),
        .i_Wdata(w_Wdata), .i_Write(w_Write), .o_Rdata(w_WDT_Rdata), .o_IRQ(w_WDT_IRQ), .o_Reset(w_Wdt_Reset)
    );

    RV_GPIO #(.P_PINS(16)) u_gpio (
        .i_Clk(i_Clk), .i_Rst(w_Rst), .i_Sel(w_Sel_GPIO), .i_Addr(w_Addr[5:0]), .i_Wdata(w_Wdata),
        .i_Byte_Enable(w_BE), .i_Write(w_Write), .i_GPIO_In({16'b0, i_GPIO_In}),
        .o_Rdata(w_GPIO_Rdata), .o_GPIO_Out(w_GPIO_Out), .o_GPIO_OE(w_GPIO_OE), .o_IRQ_Pins(), .o_IRQ(w_GPIO_IRQ)
    );

    RV_UART #(.P_DIV_RESET(P_UART_DIV)) u_uart0 (
        .i_Clk(i_Clk), .i_Rst(w_Rst), .i_Sel(w_Sel_UART0), .i_Addr(w_Addr[3:0]), .i_Wdata(w_Wdata),
        .i_Byte_Enable(w_BE), .i_Write(w_Write), .i_Read(w_Load_Done), .i_RX(i_UART0_RX), .i_CTS_N(i_UART0_CTS_N),
        .o_Rdata(w_UART0_Rdata), .o_TX(o_UART0_TX), .o_RTS_N(o_UART0_RTS_N), .o_IRQ(w_UART0_IRQ)
    );

    RV_UART #(.P_DIV_RESET(P_UART_DIV)) u_uart1 (
        .i_Clk(i_Clk), .i_Rst(w_Rst), .i_Sel(w_Sel_UART1), .i_Addr(w_Addr[3:0]), .i_Wdata(w_Wdata),
        .i_Byte_Enable(w_BE), .i_Write(w_Write), .i_Read(w_Load_Done), .i_RX(i_UART1_RX), .i_CTS_N(i_UART1_CTS_N),
        .o_Rdata(w_UART1_Rdata), .o_TX(o_UART1_TX), .o_RTS_N(o_UART1_RTS_N), .o_IRQ(w_UART1_IRQ)
    );

    RV_SPI #(.P_DIV_RESET(P_SPI_DIV)) u_spi (
        .i_Clk(i_Clk), .i_Rst(w_Rst), .i_Sel(w_Sel_SPI), .i_Addr(w_Addr[3:0]), .i_Wdata(w_Wdata),
        .i_Byte_Enable(w_BE), .i_Write(w_Write), .i_Read(w_Load_Done), .i_MISO(i_SPI_MISO),
        .o_Rdata(w_SPI_Rdata), .o_SCK(o_SPI_SCK), .o_MOSI(o_SPI_MOSI), .o_IRQ(w_SPI_IRQ), .o_Busy(w_SPI_Busy)
    );

    /* a DMA burst pulls its device's chip select low; software keeps the
       pin an output, high when idle, as it does for any SPI chip select */
    assign o_GPIO_Out = w_GPIO_Out[15:0] & ~({15'b0, w_DMA_CS_Force} << P_DMA_CS_PIN);
    assign o_GPIO_OE  = w_GPIO_OE[15:0];

endmodule
