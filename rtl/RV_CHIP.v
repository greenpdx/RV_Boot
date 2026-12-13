// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_CHIP
// Top level for layout, the pins of the chip: RV_SOC with a reset
// synchronizer and the JTAG pins shared with GPIO. 200 MHz clock.
//
// Pins
//   i_Clk, i_Rst                 clock and reset (active high)
//   flash                        SCK, CS_N, MOSI, MISO to the SPI flash
//                                that holds the program
//   o_Boot_Done                  high once the program is loaded and runs
//   GPIO                         16 pins, in, out and output enable
//   UART0, UART1                 TX, RX, RTS_N, CTS_N
//   SPI                          SCK, MOSI, MISO, chip selects are GPIO
//   i_Debug_En                   strap pin, 1 turns GPIO 12 to 15 into JTAG
//                                  GPIO 12 TCK in    GPIO 13 TMS in
//                                  GPIO 14 TDI in    GPIO 15 TDO out
//                                0 leaves them GPIO and the debug logic off.
//
// Memory is 2 KB code and 2 KB data SRAM, one SRAM macro each.

module RV_CHIP (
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
    input         i_Debug_En
);
    /* Reset synchronizer: reset goes on at once when i_Rst rises, and
       comes off two clocks after i_Rst falls, in step with the clock. */
    reg [1:0] r_Rst_Sync;
    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) r_Rst_Sync <= 2'b11;
        else       r_Rst_Sync <= {r_Rst_Sync[0], 1'b0};
    end
    wire w_Rst = r_Rst_Sync[1];

    /* GPIO 12 to 15 are JTAG while i_Debug_En is high */
    wire [15:0] w_GPIO_Out, w_GPIO_OE;
    wire        w_TDO;
    wire [15:0] w_GPIO_In = i_Debug_En ? {4'b0, i_GPIO_In[11:0]} : i_GPIO_In;
    assign o_GPIO_Out = i_Debug_En ? {w_TDO, 3'b0, w_GPIO_Out[11:0]} : w_GPIO_Out;
    assign o_GPIO_OE  = i_Debug_En ? {4'b1000, w_GPIO_OE[11:0]}      : w_GPIO_OE;

    RV_SOC u_soc (
        .i_Clk(i_Clk), .i_Rst(w_Rst),
        .i_Flash_MISO(i_Flash_MISO), .o_Flash_SCK(o_Flash_SCK), .o_Flash_CS_N(o_Flash_CS_N),
        .o_Flash_MOSI(o_Flash_MOSI), .o_Boot_Done(o_Boot_Done),
        .i_GPIO_In(w_GPIO_In), .o_GPIO_Out(w_GPIO_Out), .o_GPIO_OE(w_GPIO_OE),
        .i_UART0_RX(i_UART0_RX), .i_UART0_CTS_N(i_UART0_CTS_N), .o_UART0_TX(o_UART0_TX), .o_UART0_RTS_N(o_UART0_RTS_N),
        .i_UART1_RX(i_UART1_RX), .i_UART1_CTS_N(i_UART1_CTS_N), .o_UART1_TX(o_UART1_TX), .o_UART1_RTS_N(o_UART1_RTS_N),
        .i_SPI_MISO(i_SPI_MISO), .o_SPI_SCK(o_SPI_SCK), .o_SPI_MOSI(o_SPI_MOSI),
        .i_Debug_En(i_Debug_En), .i_TCK(i_Debug_En & i_GPIO_In[12]), .i_TMS(i_GPIO_In[13]),
        .i_TDI(i_GPIO_In[14]), .o_TDO(w_TDO)
    );

endmodule
