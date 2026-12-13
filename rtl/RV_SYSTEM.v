// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_SYSTEM
// The board: RV_CHIP with its SPI flash (RV_SPI_FLASH model). The flash
// holds the program, a plain binary from address 0 (tools/mk_flash.py),
// either from P_FLASH_INIT or loaded by the testbench into u_flash.r_Mem.
// The chip copies its first 2 KB into the code SRAM at power-up and runs it.
//
// Every chip pin except the flash comes out here. JTAG is on GPIO 12 to
// 15 when i_Debug_En is high.

module RV_SYSTEM #(
    parameter P_FLASH_INIT = ""
) (
    input         i_Clk,
    input         i_Rst,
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
    wire w_Flash_SCK, w_Flash_CS_N, w_Flash_MOSI, w_Flash_MISO;

    RV_CHIP u_chip (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_Flash_MISO(w_Flash_MISO), .o_Flash_SCK(w_Flash_SCK), .o_Flash_CS_N(w_Flash_CS_N),
        .o_Flash_MOSI(w_Flash_MOSI), .o_Boot_Done(o_Boot_Done),
        .i_GPIO_In(i_GPIO_In), .o_GPIO_Out(o_GPIO_Out), .o_GPIO_OE(o_GPIO_OE),
        .i_UART0_RX(i_UART0_RX), .i_UART0_CTS_N(i_UART0_CTS_N), .o_UART0_TX(o_UART0_TX), .o_UART0_RTS_N(o_UART0_RTS_N),
        .i_UART1_RX(i_UART1_RX), .i_UART1_CTS_N(i_UART1_CTS_N), .o_UART1_TX(o_UART1_TX), .o_UART1_RTS_N(o_UART1_RTS_N),
        .i_SPI_MISO(i_SPI_MISO), .o_SPI_SCK(o_SPI_SCK), .o_SPI_MOSI(o_SPI_MOSI),
        .i_Debug_En(i_Debug_En)
    );

    RV_SPI_FLASH #(.P_BYTES(65536), .P_INIT_FILE(P_FLASH_INIT)) u_flash (
        .i_SCK(w_Flash_SCK), .i_CS_N(w_Flash_CS_N), .i_MOSI(w_Flash_MOSI), .o_MISO(w_Flash_MISO)
    );

endmodule
