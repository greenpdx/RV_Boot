// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_IRQ_CTRL
// External interrupt controller, memory mapped, one MEIP to the core.
//
//   + 0x00   PENDING  read, write 1 to clear an edge line
//   + 0x04   ENABLE   read and write
//   + 0x08   EDGE     read and write, 1 rising edge, 0 level
//   + 0x0C   CLAIM    read, lowest pending and enabled line + 1,
//                            0 when none
//
// Lines 0 to P_LINES-1 are used, the other bits read 0. Each line goes
// through two flip-flops first, the lines are not on the core clock.
//
// Level line   pending while the synced line is high, cleared at the
//              source (the device), writing PENDING does nothing.
// Edge line    a rising edge sets pending, it stays set until software
//              writes 1 to that bit of PENDING. A new edge in the same
//              clock as the clear wins.
//
// o_MEIP is high when any line is pending and enabled, it goes to
// RV_CSR_FILE i_IRQ_Hw bit 11. i_Sel comes from RV_IO_DECODE, slot 6
// (0x1000_6000, 16 bytes), and i_Addr is the byte offset
// inside it. Reads give 0 while i_Sel is low. Byte enables are used.

module RV_IRQ_CTRL #(
    parameter        P_LINES      = 16,
    parameter [31:0] P_EDGE_RESET = 32'h0000_0000
) (
    input         i_Clk,
    input         i_Rst,
    input  [31:0] i_IRQ_Lines,
    input         i_Sel,
    input  [3:0]  i_Addr,
    input  [31:0] i_Wdata,
    input  [3:0]  i_Byte_Enable,
    input         i_Write,
    output [31:0] o_Rdata,
    output        o_MEIP
);
    localparam [3:0] c_PENDING = 4'h0;
    localparam [3:0] c_ENABLE  = 4'h4;
    localparam [3:0] c_EDGE    = 4'h8;
    localparam [3:0] c_CLAIM   = 4'hC;

    localparam [31:0] c_MASK = (P_LINES >= 32) ? 32'hFFFF_FFFF : ((32'd1 << P_LINES) - 32'd1);

    reg [31:0] r_Sync1, r_Sync2, r_Last;
    reg [31:0] r_Edge_Pend;
    reg [31:0] r_Enable;
    reg [31:0] r_Edge;

    /* ---------- address decode ---------- */
    wire        w_In   = i_Sel;
    wire [3:0]  w_Word = {i_Addr[3:2], 2'b00};
    wire        w_We   = i_Write & i_Sel;
    wire [31:0] w_Mask = {{8{i_Byte_Enable[3]}}, {8{i_Byte_Enable[2]}},
                          {8{i_Byte_Enable[1]}}, {8{i_Byte_Enable[0]}}};

    /* ---------- pending ---------- */
    wire [31:0] w_Rise    = r_Sync2 & ~r_Last;
    wire [31:0] w_Pending = ((r_Edge & r_Edge_Pend) | (~r_Edge & r_Sync2)) & c_MASK;
    wire [31:0] w_Ready   = w_Pending & r_Enable;
    wire [31:0] w_Clear   = (w_We && w_Word == c_PENDING) ? (i_Wdata & w_Mask) : 32'b0;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Sync1     <= 32'b0;
            r_Sync2     <= 32'b0;
            r_Last      <= 32'b0;
            r_Edge_Pend <= 32'b0;
            r_Enable    <= 32'b0;
            r_Edge      <= P_EDGE_RESET & c_MASK;
        end
        else begin
            r_Sync1     <= i_IRQ_Lines & c_MASK;
            r_Sync2     <= r_Sync1;
            r_Last      <= r_Sync2;
            r_Edge_Pend <= ((r_Edge_Pend & ~w_Clear) | w_Rise) & c_MASK;
            if (w_We && w_Word == c_ENABLE)
                r_Enable <= ((r_Enable & ~w_Mask) | (i_Wdata & w_Mask)) & c_MASK;
            if (w_We && w_Word == c_EDGE)
                r_Edge   <= ((r_Edge & ~w_Mask) | (i_Wdata & w_Mask)) & c_MASK;
        end
    end

    /* ---------- claim, lowest ready line + 1 ---------- */
    reg [5:0] t_Claim;
    reg [5:0] r_Claim;
    integer k;
    always @(*) begin
        t_Claim = 6'd0;
        for (k = 31; k >= 0; k = k - 1)
            if (w_Ready[k]) t_Claim = k[5:0] + 6'd1;
        r_Claim = t_Claim;
    end

    /* ---------- read ---------- */
    assign o_Rdata = !w_In                  ? 32'b0 :
                     (w_Word == c_PENDING)  ? w_Pending :
                     (w_Word == c_ENABLE)   ? r_Enable :
                     (w_Word == c_EDGE)     ? r_Edge :
                                              {26'b0, r_Claim};

    assign o_MEIP = (w_Ready != 32'b0);

endmodule
