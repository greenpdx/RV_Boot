// RV_SPI_LOADER
// Boot: copies the program from the SPI flash into the code SRAM, then
// lets the core run. No header, no length, no checks: whatever is in the
// first P_CODE_BYTES bytes of the flash runs.
//
//   1. After i_Rst the core is held in reset (o_Done low) and the loader
//      waits P_DELAY clocks, for the flash to power up.
//   2. It pulls CS low and sends READ (0x03) with address 0, then reads
//      P_CODE_BYTES bytes. Every 4 bytes make one word, the first byte in
//      bits 7:0 (little endian, as the core stores words), written to the
//      code SRAM at word 0, 1, 2, ... through o_Sel / o_Addr / o_Wdata.
//   3. It raises CS and sets o_Done: the core starts at address 0 and the
//      flash pins belong to RV_DMA from then on. Only i_Rst starts a new
//      load.
//
// SPI mode 0, MSB first: SCK idles low, the flash takes MOSI on the rising
// edge and changes MISO on the falling edge, so the loader changes MOSI
// on the falling edge and samples MISO on the rising edge. Each half of
// the SCK period is P_DIV + 1 clocks: P_DIV 1 gives SCK = clock / 4.
//
// A word write is one clock, and a word takes 32 SCK periods to arrive,
// so the write never waits.

module RV_SPI_LOADER #(
    parameter [31:0] P_CODE_BYTES = 32'd2048,   // a multiple of 4
    parameter [7:0]  P_DIV        = 8'd1,
    parameter [19:0] P_DELAY      = 20'd200000  // 1 ms at 200 MHz
) (
    input         i_Clk,
    input         i_Rst,
    /* flash */
    input         i_Flash_MISO,
    output        o_Flash_SCK,
    output        o_Flash_CS_N,
    output        o_Flash_MOSI,
    /* code SRAM port 0, one word write per word */
    output        o_Sel,
    output [31:0] o_Addr,
    output [31:0] o_Wdata,
    /* boot done: the core may run */
    output        o_Done
);
    localparam [1:0] S_WAIT = 2'd0;   // power-up delay
    localparam [1:0] S_XFER = 2'd1;   // command, address and data on SPI
    localparam [1:0] S_DONE = 2'd2;   // loaded, the core runs

    localparam [31:0] c_CMD   = 32'h0300_0000;          // READ, address 0
    localparam [31:0] c_BITS  = 32 + 8 * P_CODE_BYTES;  // SCK periods in all

    reg [1:0]  r_State;
    reg [19:0] r_Delay;
    reg [7:0]  r_Div;        // clocks left in this half of the SCK period
    reg        r_SCK;
    reg [31:0] r_Bit;        // rising SCK edges so far
    reg [31:0] r_Cmd;        // command and address, shifted out MSB first
    reg [6:0]  r_Byte;       // the bits of the byte taken so far
    reg [31:0] r_Word;       // the word coming in, first byte lowest
    reg        r_Sel;
    reg [31:0] r_Addr;

    wire w_Half = (r_Div == 8'd0);        // this clock ends a half period
    wire w_Rise = w_Half & ~r_SCK;        // SCK goes high now
    wire w_Fall = w_Half &  r_SCK;        // SCK goes low now

    /* the bit taken at this rising edge, and where it lands */
    wire       w_Data_Bit = (r_Bit >= 32'd32);
    wire [2:0] w_Bit_In_Byte = r_Bit[2:0];               // 7 is the last bit of a byte
    wire [1:0] w_Byte_In_Word = r_Bit[4:3];              // 3 is the last byte of a word
    wire [7:0] w_Byte_Next = {r_Byte[6:0], i_Flash_MISO};

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_State <= S_WAIT;
            r_Delay <= P_DELAY;
            r_Div   <= P_DIV;
            r_SCK   <= 1'b0;
            r_Bit   <= 32'd0;
            r_Cmd   <= c_CMD;
            r_Byte  <= 7'd0;
            r_Word  <= 32'd0;
            r_Sel   <= 1'b0;
            r_Addr  <= 32'd0;
        end
        else begin
            r_Sel <= 1'b0;
            case (r_State)
                S_WAIT:
                    if (r_Delay == 20'd0) r_State <= S_XFER;
                    else                  r_Delay <= r_Delay - 20'd1;

                S_XFER: begin
                    r_Div <= w_Half ? P_DIV : r_Div - 8'd1;
                    if (w_Rise) begin
                        r_SCK <= 1'b1;
                        r_Bit <= r_Bit + 32'd1;
                        if (w_Data_Bit) begin
                            r_Byte <= w_Byte_Next[6:0];
                            if (w_Bit_In_Byte == 3'd7) begin
                                r_Word <= {w_Byte_Next, r_Word[31:8]};
                                if (w_Byte_In_Word == 2'd3) r_Sel <= 1'b1;   // write next clock
                            end
                        end
                    end
                    if (w_Fall) begin
                        r_SCK <= 1'b0;
                        r_Cmd <= {r_Cmd[30:0], 1'b0};
                        if (r_Bit == c_BITS) r_State <= S_DONE;
                    end
                    /* the word address steps after each write */
                    if (r_Sel) r_Addr <= r_Addr + 32'd4;
                end

                default: ;   // S_DONE: stay until the next reset
            endcase
        end
    end

    assign o_Flash_SCK  = r_SCK;
    assign o_Flash_CS_N = (r_State != S_XFER);
    assign o_Flash_MOSI = r_Cmd[31];
    assign o_Sel        = r_Sel;
    assign o_Addr       = r_Addr;
    assign o_Wdata      = r_Word;
    assign o_Done       = (r_State == S_DONE);

endmodule
