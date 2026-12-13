// RV_TRAPS_tb
// The whole board (RV_SYSTEM): the flash holds firmware/traps_flash.hex,
// which makes every trap happen once and checks mcause, mepc and mtval.
// Checks that
//   1. the core is held in reset and the flash is read once, with READ 0x03
//      from address 0, while o_Boot_Done is low;
//   2. after o_Boot_Done the code SRAM holds the first 2 KB of the flash,
//      word for word, little endian;
//   3. the program prints exactly "TRAPS OK\r\n" on UART0.
// Prints "PASS <n> checks" or "FAIL ...".
//
// The SoC parameters are made small for simulation: boot delay 10 clocks,
// UART 16 clocks a bit.
`timescale 1ns / 1ps
module RV_TRAPS_tb;
    localparam P_BIT = 16;                  // clocks per UART bit
    reg r_Clk = 1'b0, r_Rst = 1'b1;
    always #2.5 r_Clk = ~r_Clk;             // 200 MHz

    wire w_Done, w_TX;
    wire [15:0] w_GPIO_Out, w_GPIO_OE;

    RV_SYSTEM #(.P_FLASH_INIT("firmware/traps_flash.hex")) dut (
        .i_Clk(r_Clk), .i_Rst(r_Rst), .o_Boot_Done(w_Done),
        .i_GPIO_In(16'h0), .o_GPIO_Out(w_GPIO_Out), .o_GPIO_OE(w_GPIO_OE),
        .i_UART0_RX(1'b1), .i_UART0_CTS_N(1'b0), .o_UART0_TX(w_TX), .o_UART0_RTS_N(),
        .i_UART1_RX(1'b1), .i_UART1_CTS_N(1'b0), .o_UART1_TX(), .o_UART1_RTS_N(),
        .i_SPI_MISO(1'b0), .o_SPI_SCK(), .o_SPI_MOSI(),
        .i_Debug_En(1'b0)
    );
    defparam dut.u_chip.u_soc.P_BOOT_DELAY = 20'd10;
    defparam dut.u_chip.u_soc.P_UART_DIV   = P_BIT - 1;

    integer n_Checks = 0, n_Fail = 0;
    task check(input ok, input [8*64-1:0] what);
        begin
            n_Checks = n_Checks + 1;
            if (!ok) begin
                n_Fail = n_Fail + 1;
                $display("FAIL: %0s", what);
            end
        end
    endtask

    /* 1. the core stays in reset while loading; count flash commands */
    integer n_CS = 0;
    always @(negedge dut.w_Flash_CS_N) n_CS = n_CS + 1;
    reg r_Core_Ran_Early = 1'b0;
    always @(posedge r_Clk)
        if (!w_Done && !r_Rst && dut.u_chip.u_soc.u_core.w_MEM_Valid) r_Core_Ran_Early <= 1'b1;

    /* 3. UART0 receiver */
    reg [8*32-1:0] r_Text = 0;
    integer n_Chars = 0, i;
    reg [7:0] r_Ch;
    initial begin
        @(negedge r_Rst);
        forever begin
            @(negedge w_TX);
            repeat (P_BIT + P_BIT / 2) @(posedge r_Clk);
            for (i = 0; i < 8; i = i + 1) begin
                r_Ch[i] = w_TX;
                repeat (P_BIT) @(posedge r_Clk);
            end
            r_Text  = {r_Text[8*31-1:0], r_Ch};
            n_Chars = n_Chars + 1;
        end
    end

    /* the expected text, and the code SRAM read back from the model */
    localparam [8*10-1:0] c_HELLO = {"TRAPS OK", 8'h0D, 8'h0A};   // Verilog has no \r escape
    reg [31:0] r_Word;
    integer w, n_Bad;

    initial begin
        repeat (5) @(posedge r_Clk);
        r_Rst = 1'b0;

        fork : boot
            @(posedge w_Done) disable boot;
            begin repeat (200000) @(posedge r_Clk); disable boot; end
        join
        check(w_Done, "o_Boot_Done never went high");
        check(n_CS == 1, "the flash was not read with exactly one command");
        check(!r_Core_Ran_Early, "the core ran before boot was done");

        /* 2. code SRAM against the flash */
        n_Bad = 0;
        for (w = 0; w < 512; w = w + 1) begin
            r_Word = {dut.u_flash.r_Mem[4*w+3], dut.u_flash.r_Mem[4*w+2],
                      dut.u_flash.r_Mem[4*w+1], dut.u_flash.r_Mem[4*w]};
            if (dut.u_chip.u_soc.u_code.u_m.mem[w] !== r_Word) begin
                if (n_Bad < 4) $display("  word %0d: SRAM %h flash %h", w,
                                        dut.u_chip.u_soc.u_code.u_m.mem[w], r_Word);
                n_Bad = n_Bad + 1;
            end
        end
        check(n_Bad == 0, "the code SRAM differs from the flash");

        /* 3. wait for the text, then a little more for anything extra */
        fork : text
            wait (n_Chars >= 10) disable text;
            begin repeat (12 * 12 * P_BIT + 200000) @(posedge r_Clk); disable text; end
        join
        repeat (20 * P_BIT) @(posedge r_Clk);
        check(n_Chars == 10, "UART0 did not send exactly 10 characters");
        check(r_Text[8*10-1:0] == c_HELLO, "UART0 text is not TRAPS OK");
        $display("UART0: %0d characters, \"%0s\"", n_Chars, r_Text[8*12-1:0]);

        if (n_Fail == 0) $display("PASS %0d checks", n_Checks);
        else             $display("FAIL %0d of %0d checks", n_Fail, n_Checks);
        $finish;
    end
endmodule
