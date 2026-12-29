// RV_JTAG_FLASH_tb
// Reprogramming the SPI flash over JTAG, with no code on the chip taking
// part: the debugger (this bench, driving the real GPIO 12-15 JTAG pins
// of RV_SYSTEM) halts the core, stages the new image in the data SRAM
// over the debug module's system bus, and drives the DMA's ERASE and
// FLASH_PG modes to write the flash. tools/jtag_flash.py performs the
// same sequence on real hardware; keep the two in step.
//
// The one subtlety: while the core is halted the debugger owns the bus
// (RV_BUS_ARB), so a DMA transfer that reads or writes memory would
// starve. The bench parks the core on a spin stub (one jal-to-self
// planted at the top of the code SRAM, dpc pointed at it with an
// abstract command) and resumes it while each DMA transfer runs,
// halting again to poll STATUS.
//
// The flash starts with firmware/hello_flash.hex and the bench writes
// firmware/jtag_hello_flash.hex over JTAG. Checks:
//   1. the old image boots and prints "Hello, world!"
//   2. IDCODE and DTMCS read back as the RTL defines them
//   3. the hart halts (dmstatus allhalted), even out of its WFI sleep
//   4. dpc writes and reads back over abstract commands, cmderr 0
//   5. ERASE then FLASH_PG run to DONE with no error, and the DMA's
//      CRC-16 of the programmed bytes matches the image
//   6. a FLASH_RD readback (into a DMA-ZEROed data SRAM) matches too:
//      the image CRC again, and a spot word over the system bus
//   7. no sberror, no sbbusyerror, and the flash model saw no protocol
//      violation
//   8. the image written into the code SRAM over the system bus runs
//      after ndmreset: "Flashed over JTAG!" with no power cycle
//   9. a hard reset re-runs the boot loader from the flash: the new
//      image loads and prints "Flashed over JTAG!" again
// Prints "PASS <n> checks" or "FAIL ...".
`timescale 1ns / 1ps
module RV_JTAG_FLASH_tb;
    localparam P_BIT = 16;                  // clocks per UART bit
    reg r_Clk = 1'b0, r_Rst = 1'b1;
    always #2.5 r_Clk = ~r_Clk;             // 200 MHz

    /* JTAG on GPIO: 12 TCK, 13 TMS, 14 TDI in; 15 TDO out */
    reg  TCK = 1'b0, TMS = 1'b1, TDI = 1'b0;
    wire TDO;

    wire w_Done, w_TX;
    wire [15:0] w_GPIO_Out, w_GPIO_OE;
    assign TDO = w_GPIO_Out[15];

    RV_SYSTEM #(.P_FLASH_INIT("firmware/hello_flash.hex")) dut (
        .i_Clk(r_Clk), .i_Rst(r_Rst), .o_Boot_Done(w_Done),
        .i_GPIO_In({1'b0, TDI, TMS, TCK, 12'h0}),
        .o_GPIO_Out(w_GPIO_Out), .o_GPIO_OE(w_GPIO_OE),
        .i_UART0_RX(1'b1), .i_UART0_CTS_N(1'b0), .o_UART0_TX(w_TX), .o_UART0_RTS_N(),
        .i_UART1_RX(1'b1), .i_UART1_CTS_N(1'b0), .o_UART1_TX(), .o_UART1_RTS_N(),
        .i_SPI_MISO(1'b0), .o_SPI_SCK(), .o_SPI_MOSI(),
        .i_Debug_En(1'b1)
    );
    defparam dut.u_chip.u_soc.P_BOOT_DELAY = 20'd10;
    defparam dut.u_chip.u_soc.P_UART_DIV   = P_BIT - 1;

    /* ---------- the addresses the script uses too ---------- */
    localparam [31:0] A_CODE   = 32'h0000_0000;   // code SRAM, 2 KB
    localparam [31:0] A_DATA   = 32'h0001_0000;   // data SRAM, 2 KB, the staging area
    localparam [31:0] A_STUB   = 32'h0000_07FC;   // the spin stub, top of code SRAM
    localparam [31:0] C_STUB   = 32'h0000_006F;   // jal x0, 0
    localparam [31:0] DMA_SRC  = 32'h1000_4000;
    localparam [31:0] DMA_DST  = 32'h1000_4004;
    localparam [31:0] DMA_LEN  = 32'h1000_4008;
    localparam [31:0] DMA_CTRL = 32'h1000_400C;
    localparam [31:0] DMA_STAT = 32'h1000_4010;
    localparam [31:0] DMA_CRC  = 32'h1000_4014;
    /* DMI addresses (debug spec 0.13.2) */
    localparam [6:0] A_DATA0 = 7'h04, A_DMCTL = 7'h10, A_DMSTAT = 7'h11;
    localparam [6:0] A_ACS = 7'h16, A_CMD = 7'h17;
    localparam [6:0] A_SBCS = 7'h38, A_SBA = 7'h39, A_SBD = 7'h3C;
    localparam [31:0] SBCS_WR = 32'h0004_0000;              // sbaccess 2
    localparam [31:0] SBCS_RD = 32'h0014_0000;              // + sbreadonaddr
    localparam [31:0] SBCS_WR_INC = 32'h0005_0000;          // + sbautoincrement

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

    /* ---------- UART0 receiver (RV_HELLO_tb's) ---------- */
    reg [8*24-1:0] r_Text = 0;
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
            r_Text  = {r_Text[8*23-1:0], r_Ch};
            n_Chars = n_Chars + 1;
        end
    end
    localparam [8*15-1:0] c_HELLO = {"Hello, world!", 8'h0D, 8'h0A};
    localparam [8*20-1:0] c_JTAG  = {"Flashed over JTAG!", 8'h0D, 8'h0A};

    task wait_chars(input integer upto, input [8*32-1:0] what);
        integer g;
        begin
            g = 0;
            while (n_Chars < upto && g < 3000000) begin @(posedge r_Clk); g = g + 1; end
            check(n_Chars == upto, what);
        end
    endtask

    /* ---------- JTAG driver, TCK period 60 ns ---------- */
    reg tdo_s;
    task clk(input tms, input tdi);
        begin
            TMS = tms; TDI = tdi;
            #30 TCK = 1'b1;
            #30 TCK = 1'b0;
            #1 tdo_s = TDO;
        end
    endtask

    task idle(input integer n);              // Run-Test/Idle
        integer k;
        begin for (k = 0; k < n; k = k + 1) clk(0, 0); end
    endtask

    task tap_reset;                          // 5 TMS highs, then RTI
        integer k;
        begin for (k = 0; k < 6; k = k + 1) clk(1, 0); clk(0, 0); end
    endtask

    task shift_ir(input [4:0] v);
        integer k;
        begin
            clk(1, 0); clk(1, 0); clk(0, 0); clk(0, 0);
            for (k = 0; k < 5; k = k + 1) clk(k == 4, v[k]);
            clk(1, 0); clk(0, 0);
        end
    endtask

    reg [40:0] got;
    task shift_dr(input integer n, input [40:0] v);
        integer k;
        begin
            clk(1, 0); clk(0, 0); clk(0, 0);
            got = 0;
            for (k = 0; k < n; k = k + 1) begin
                got[k] = tdo_s;
                clk(k == n - 1, v[k]);
            end
            clk(1, 0); clk(0, 0);
        end
    endtask

    /* ---------- DMI: a write, or a read in two scans ---------- */
    task dmi_wr(input [6:0] a, input [31:0] d);
        begin
            shift_dr(41, {a, d, 2'd2});
            idle(6);
        end
    endtask

    reg [31:0] v;                            // dmi_rd's answer
    task dmi_rd(input [6:0] a);
        begin
            shift_dr(41, {a, 32'b0, 2'd1});
            idle(6);
            shift_dr(41, 41'b0);             // op 0: fetch the result
            if (got[1:0] != 2'd0) check(1'b0, "DMI op came back busy");
            v = got[33:2];
            idle(6);
        end
    endtask

    /* ---------- system bus access, core halted ---------- */
    task sb_wr(input [31:0] a, input [31:0] d);
        begin dmi_wr(A_SBCS, SBCS_WR); dmi_wr(A_SBA, a); dmi_wr(A_SBD, d); end
    endtask
    task sb_rd(input [31:0] a);              // answer in v
        begin dmi_wr(A_SBCS, SBCS_RD); dmi_wr(A_SBA, a); dmi_rd(A_SBD); end
    endtask

    /* ---------- halt, resume, park ---------- */
    task halt_hart;
        integer g;
        begin
            dmi_wr(A_DMCTL, 32'h8000_0001);          // haltreq | dmactive
            g = 0; v = 0;
            while (!v[9] && g < 100) begin dmi_rd(A_DMSTAT); g = g + 1; end
            if (!v[9]) check(1'b0, "hart did not halt");
            dmi_wr(A_DMCTL, 32'h0000_0001);          // drop haltreq
        end
    endtask

    task resume_hart;
        integer g;
        begin
            dmi_wr(A_DMCTL, 32'h4000_0001);          // resumereq | dmactive
            g = 0; v = 0;
            while (!v[17] && g < 100) begin dmi_rd(A_DMSTAT); g = g + 1; end
            if (!v[17]) check(1'b0, "hart did not resume");
        end
    endtask

    /* start bit already written to DMA_CTRL: let the DMA have the bus
       (resume the parked core), poll STATUS over halt windows, end halted
       with DONE checked and cleared */
    task dma_wait_done(input [8*16-1:0] what);
        integer g;
        reg busy;
        begin
            busy = 1'b1; g = 0;
            while (busy && g < 100) begin
                resume_hart;
                idle(400);                           // let the transfer run
                halt_hart;
                sb_rd(DMA_STAT);
                busy = v[0];
                g = g + 1;
            end
            check(!busy && v[1] && !v[2], what);     // DONE, no ERROR
            sb_wr(DMA_STAT, 32'h6);                  // clear DONE and ERROR
        end
    endtask

    /* ---------- CRC-16/CCITT-FALSE, as the DMA computes it ---------- */
    function [15:0] crc16(input [15:0] c, input [7:0] b);
        integer k;
        reg [15:0] x;
        begin
            x = c ^ {b, 8'h00};
            for (k = 0; k < 8; k = k + 1)
                x = x[15] ? ((x << 1) ^ 16'h1021) : (x << 1);
            crc16 = x;
        end
    endfunction

    /* ---------- the new image ---------- */
    reg [7:0] r_Img [0:2047];                // mk_flash.py pads to 2048
    reg [15:0] r_CRC;
    integer w, g2;

    initial begin
        $readmemh("firmware/jtag_hello_flash.hex", r_Img);
        r_CRC = 16'hFFFF;
        for (w = 0; w < 2048; w = w + 1) r_CRC = crc16(r_CRC, r_Img[w]);

        repeat (5) @(posedge r_Clk);
        r_Rst = 1'b0;

        /* 1. the old image boots and says hello */
        fork : boot
            @(posedge w_Done) disable boot;
            begin repeat (200000) @(posedge r_Clk); disable boot; end
        join
        check(w_Done, "boot of the old image");
        wait_chars(15, "old image prints 15 chars");
        check(r_Text[8*15-1:0] == c_HELLO, "old image says Hello, world!");

        /* 2. JTAG: IDCODE and DTMCS */
        tap_reset;
        shift_ir(5'h01);                     // IDCODE
        shift_dr(32, 41'b0);
        check(got[31:0] == 32'h1525_6001, "IDCODE");
        shift_ir(5'h10);                     // DTMCS
        shift_dr(32, 41'b0);
        check(got[31:0] == 32'h0000_4071, "DTMCS: version 1, abits 7, idle 4");
        shift_ir(5'h11);                     // DMI from here on

        /* 3. debug module up, halt the hart (it sleeps in WFI) */
        dmi_wr(A_DMCTL, 32'h0000_0001);      // dmactive
        dmi_rd(A_DMCTL);
        check(v[0], "dmactive");
        halt_hart;

        /* 4. park: spin stub into the code SRAM, dpc onto it */
        sb_wr(A_STUB, C_STUB);
        dmi_wr(A_DATA0, A_STUB);
        dmi_wr(A_CMD, 32'h0023_07b1);        // write dpc
        dmi_wr(A_CMD, 32'h0022_07b1);        // read it back
        dmi_rd(A_DATA0);
        check(v == A_STUB, "dpc reads back");
        dmi_rd(A_ACS);
        check(v[12:8] == 5'd0, "abstractcs: no cmderr, not busy");

        /* 5. erase sector 0 (the 2 KB image fits in one 4 KB sector),
           then stage the image and program it */
        sb_wr(DMA_DST, 32'h0);
        sb_wr(DMA_LEN, 32'd1);               // 1 sector of 4 KB
        sb_wr(DMA_CTRL, 32'h8000_0005);      // start | ERASE
        dma_wait_done("ERASE");

        dmi_wr(A_SBCS, SBCS_WR_INC);         // stage: 512 words, autoincrement
        dmi_wr(A_SBA, A_DATA);
        for (w = 0; w < 2048; w = w + 4)
            dmi_wr(A_SBD, {r_Img[w+3], r_Img[w+2], r_Img[w+1], r_Img[w]});
        sb_rd(A_DATA);                       // spot check the staging
        check(v == {r_Img[3], r_Img[2], r_Img[1], r_Img[0]}, "staged word 0");

        sb_wr(DMA_SRC, A_DATA);
        sb_wr(DMA_DST, 32'h0);
        sb_wr(DMA_LEN, 32'd2048);
        sb_wr(DMA_CRC, 32'hFFFF);
        sb_wr(DMA_CTRL, 32'h8000_0014);      // start | CRC | FLASH_PG
        dma_wait_done("FLASH_PG");
        sb_rd(DMA_CRC);
        check(v[15:0] == r_CRC, "programmed bytes CRC");

        /* 6. verify: zero the staging area, read the flash back, CRC */
        sb_wr(DMA_DST, A_DATA);
        sb_wr(DMA_LEN, 32'd2048);
        sb_wr(DMA_CTRL, 32'h8000_0009);      // start | ZERO
        dma_wait_done("ZERO");
        sb_wr(DMA_SRC, 32'h0);
        sb_wr(DMA_DST, A_DATA);
        sb_wr(DMA_LEN, 32'd2048);
        sb_wr(DMA_CRC, 32'hFFFF);
        sb_wr(DMA_CTRL, 32'h8000_0012);      // start | CRC | FLASH_RD
        dma_wait_done("FLASH_RD");
        sb_rd(DMA_CRC);
        check(v[15:0] == r_CRC, "read-back CRC");
        sb_rd(A_DATA + 32'h40);
        check(v == {r_Img[67], r_Img[66], r_Img[65], r_Img[64]}, "read-back word 16");

        /* 7. the error flags stayed clean */
        dmi_rd(A_SBCS);
        check(v[14:12] == 3'd0 && !v[22], "no sberror, no sbbusyerror");
        check(dut.u_flash.r_Viol == 0, "flash model: no protocol violation");

        /* 8. run it now: the image into the code SRAM, then ndmreset.
           The loader does not re-run on ndmreset; the SRAM content does. */
        dmi_wr(A_SBCS, SBCS_WR_INC);
        dmi_wr(A_SBA, A_CODE);
        for (w = 0; w < 2048; w = w + 4)
            dmi_wr(A_SBD, {r_Img[w+3], r_Img[w+2], r_Img[w+1], r_Img[w]});
        dmi_wr(A_DMCTL, 32'h0000_0003);      // ndmreset | dmactive
        idle(40);
        dmi_wr(A_DMCTL, 32'h0000_0001);      // release it
        wait_chars(35, "ndmreset image prints 20 chars");
        check(r_Text[8*20-1:0] == c_JTAG, "ndmreset: Flashed over JTAG!");

        /* 9. the real thing: a hard reset re-runs the loader from flash */
        r_Rst = 1'b1;
        repeat (10) @(posedge r_Clk);
        r_Rst = 1'b0;
        fork : boot2
            @(posedge w_Done) disable boot2;
            begin repeat (200000) @(posedge r_Clk); disable boot2; end
        join
        check(w_Done, "boot of the flashed image");
        wait_chars(55, "flashed image prints 20 chars");
        check(r_Text[8*20-1:0] == c_JTAG, "hard reset: Flashed over JTAG!");

        if (n_Fail == 0) $display("PASS %0d checks", n_Checks);
        else             $display("FAIL %0d of %0d checks", n_Fail, n_Checks);
        $finish;
    end

    initial begin
        #60_000_000;                         // 60 ms and still not done
        $display("FAIL timeout");
        $finish;
    end

endmodule
