// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// verilator lint_off BLKSEQ
// verilator lint_off WIDTHEXPAND
// verilator lint_off WIDTHTRUNC
// RV_SPI_FLASH
// SIMULATION MODEL of a small SPI NOR flash (W25Q style), for RV_SYSTEM
// and the RV_DMA tests. Not for layout, the real flash is a separate
// chip on the board.
//
// Commands, SPI mode 0, MSB first, CS high ends a command
//   0x03 READ   24 bit address, then data while CS stays low. The
//               address wraps at P_BYTES.
//   0x06 WREN   sets the write enable latch (WEL)
//   0x04 WRDI   clears WEL
//   0x05 RDSR   status bytes while CS stays low, bit 0 WIP, bit 1 WEL
//   0x02 PP     24 bit address, then data bytes. Each byte is ANDed into
//               the flash (NOR flash only clears bits). The address wraps
//               inside its 256 byte page. Needs WEL. When CS goes high
//               WIP is set and WEL is cleared.
//   0x20 SE     24 bit address, erases its 4 KB sector to 0xFF. Needs
//               WEL. When CS goes high WIP is set and WEL is cleared.
// MOSI is taken on the rising SCK edge, MISO changes on the falling
// edge. Unknown commands are ignored and MISO stays high.
//
// Busy time is counted in status reads, not in time, so a test does not
// depend on the clock. After a page program WIP reads 1 for P_PG_POLLS
// status bytes, after an erase for P_SE_POLLS.
//
// r_Viol counts protocol mistakes a test can check through the
// hierarchy, a READ, PP or SE while WIP, a PP or SE without WEL, or a
// SE with the wrong number of address bits.
//
// Contents
//   P_INIT_FILE  hex file for $readmemh, one byte per line, from address
//                0. Leave it empty and fill r_Mem from the testbench.
//   Bytes not loaded read as 0xFF, like erased flash.

module RV_SPI_FLASH #(
    parameter P_BYTES     = 65536,
    parameter P_INIT_FILE = "",
    parameter P_PG_POLLS  = 3,
    parameter P_SE_POLLS  = 5
) (
    input  i_SCK,
    input  i_CS_N,
    input  i_MOSI,
    output o_MISO
);
    reg [7:0]  r_Mem [0:P_BYTES-1];
    reg [7:0]  r_Cmd;
    reg [23:0] r_Addr;
    reg [5:0]  r_Count;      /* command and address bits taken, stops at 32 */
    reg [2:0]  r_DBit;
    reg [7:0]  r_DByte;
    reg [7:0]  r_Pg_Off;
    integer    r_Prog_N;
    integer    r_Wip_Cnt;
    reg        r_WEL;
    reg        r_Run;
    reg [23:0] r_Ptr;
    reg [2:0]  r_Idx;
    reg [7:0]  r_Stat;
    reg        r_MISO;
    integer    r_Viol;
    integer    k;

    wire w_WIP = (r_Wip_Cnt != 0);

    initial begin
        for (k = 0; k < P_BYTES; k = k + 1) r_Mem[k] = 8'hFF;
        if (P_INIT_FILE != "") $readmemh(P_INIT_FILE, r_Mem);
        r_Viol    = 0;
        r_Wip_Cnt = 0;
        r_WEL     = 1'b0;
        r_Prog_N  = 0;
    end

    /* command, address and data in, on the rising edge. CS high ends it. */
    always @(posedge i_SCK or posedge i_CS_N) begin
        if (i_CS_N) begin
            if (r_Cmd == 8'h06 && r_Count == 6'd8) r_WEL = 1'b1;
            if (r_Cmd == 8'h04 && r_Count == 6'd8) r_WEL = 1'b0;
            if (r_Cmd == 8'h02 && r_Count == 6'd32) begin
                if (!r_WEL || w_WIP) r_Viol = r_Viol + 1;
                else if (r_Prog_N > 0) begin
                    r_Wip_Cnt = P_PG_POLLS;
                    r_WEL     = 1'b0;
                end
            end
            if (r_Cmd == 8'h20) begin
                if (r_Count != 6'd32 || !r_WEL || w_WIP) r_Viol = r_Viol + 1;
                else begin
                    for (k = 0; k < 4096; k = k + 1)
                        r_Mem[({r_Addr[23:12], 12'h000} + k) % P_BYTES] = 8'hFF;
                    r_Wip_Cnt = P_SE_POLLS;
                    r_WEL     = 1'b0;
                end
            end
            r_Count  = 6'd0;
            r_Cmd    = 8'h00;
            r_Addr   = 24'h0;
            r_DBit   = 3'd0;
            r_DByte  = 8'h00;
            r_Pg_Off = 8'h00;
            r_Prog_N = 0;
        end
        else if (r_Count < 6'd32 && !(r_Count >= 6'd8 && (r_Cmd == 8'h05 || r_Cmd == 8'h06 || r_Cmd == 8'h04))) begin
            if (r_Count < 6'd8) r_Cmd  = {r_Cmd[6:0], i_MOSI};
            else                r_Addr = {r_Addr[22:0], i_MOSI};
            r_Count = r_Count + 6'd1;
            if (r_Count == 6'd32 && r_Cmd == 8'h03 && w_WIP) r_Viol = r_Viol + 1;
        end
        else begin
            /* data phase, or status bytes for RDSR */
            r_DByte = {r_DByte[6:0], i_MOSI};
            r_DBit  = r_DBit + 3'd1;
            if (r_DBit == 3'd0) begin
                if (r_Cmd == 8'h05 && r_Wip_Cnt > 0)
                    r_Wip_Cnt = r_Wip_Cnt - 1;
                if (r_Cmd == 8'h02 && r_WEL && !w_WIP) begin
                    r_Mem[{r_Addr[23:8], r_Addr[7:0] + r_Pg_Off} % P_BYTES] =
                        r_Mem[{r_Addr[23:8], r_Addr[7:0] + r_Pg_Off} % P_BYTES] & r_DByte;
                    r_Pg_Off = r_Pg_Off + 8'd1;
                    r_Prog_N = r_Prog_N + 1;
                end
            end
        end
    end

    /* data out, on the falling edge */
    always @(negedge i_SCK or posedge i_CS_N) begin
        if (i_CS_N) begin
            r_Run  <= 1'b0;
            r_Ptr  <= 24'h0;
            r_Idx  <= 3'd7;
            r_MISO <= 1'b1;
        end
        else if (r_Cmd == 8'h03 && r_Count == 6'd32) begin
            if (!r_Run) begin
                r_Run  <= 1'b1;
                r_Ptr  <= r_Addr;
                r_MISO <= r_Mem[r_Addr % P_BYTES][7];
                r_Idx  <= 3'd6;
            end
            else begin
                r_MISO <= r_Mem[r_Ptr % P_BYTES][r_Idx];
                if (r_Idx == 3'd0) r_Ptr <= r_Ptr + 24'd1;
                r_Idx <= r_Idx - 3'd1;
            end
        end
        else if (r_Cmd == 8'h05 && r_Count == 6'd8) begin
            if (!r_Run || r_Idx == 3'd7) begin
                r_Run  <= 1'b1;
                r_Stat <= {6'b0, r_WEL, w_WIP};
                r_MISO <= 1'b0;
                r_Idx  <= 3'd6;
            end
            else begin
                r_MISO <= r_Stat[r_Idx];
                r_Idx  <= r_Idx - 3'd1;
            end
        end
    end

    assign o_MISO = r_MISO;
endmodule
