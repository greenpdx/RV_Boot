// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RV_GPIO
// General purpose pins, memory mapped, up to 32 pins.
//
//   + 0x00   OUT      read and write, output value of each pin
//   + 0x04   SET      write 1 sets OUT bits, reads OUT
//   + 0x08   CLEAR    write 1 clears OUT bits, reads OUT
//   + 0x0C   TOGGLE   write 1 flips OUT bits, reads OUT
//   + 0x10   DIR      read and write, 1 drives the pin
//   + 0x14   IN       read only, pin value after two flip-flops
//   + 0x18   IRQ_EN   read and write, 1 lets the pin interrupt
//   + 0x1C   IRQ_EDGE read and write, 1 edge, 0 level
//   + 0x20   IRQ_POL  read and write, 1 rising or high, 0 falling or low
//   + 0x24   IRQ_PEND read, edge bits clear by writing 1
//
// SET, CLEAR and TOGGLE change only the bits written as 1, so code in an
// interrupt never undoes a change made in the main loop. Byte enables
// are used on every register. OUT resets to P_OUT_RESET (all 1 so chip
// selects stay high) and DIR to P_DIR_RESET (all inputs).
//
// A level pin is pending while it is at its active level, an edge pin is
// pending from its active edge until software writes 1 to its PEND bit.
// A new edge in the same clock as the clear wins. Changing IRQ_EDGE or
// IRQ_POL clears nothing, so clear PEND after changing them.
//
// o_IRQ_Pins has one pending and enabled bit per pin, for routing pins
// to separate lines of RV_IRQ_CTRL. o_IRQ is the OR of them.
// i_Sel comes from RV_IO_DECODE, slot 0 at 0x1000_0000 by default.
// i_Addr is the byte offset inside it. Reads give 0 while i_Sel is low,
// so device read data can be joined with OR.

module RV_GPIO #(
    parameter        P_PINS      = 16,
    parameter [31:0] P_OUT_RESET = 32'hFFFF_FFFF,
    parameter [31:0] P_DIR_RESET = 32'h0000_0000
) (
    input         i_Clk,
    input         i_Rst,
    input         i_Sel,
    input  [5:0]  i_Addr,
    input  [31:0] i_Wdata,
    input  [3:0]  i_Byte_Enable,
    input         i_Write,
    input  [31:0] i_GPIO_In,
    output [31:0] o_Rdata,
    output [31:0] o_GPIO_Out,
    output [31:0] o_GPIO_OE,
    output [31:0] o_IRQ_Pins,
    output        o_IRQ
);
    localparam [5:0] c_OUT    = 6'h00;
    localparam [5:0] c_SET    = 6'h04;
    localparam [5:0] c_CLEAR  = 6'h08;
    localparam [5:0] c_TOGGLE = 6'h0C;
    localparam [5:0] c_DIR    = 6'h10;
    localparam [5:0] c_IN     = 6'h14;
    localparam [5:0] c_EN     = 6'h18;
    localparam [5:0] c_EDGE   = 6'h1C;
    localparam [5:0] c_POL    = 6'h20;
    localparam [5:0] c_PEND   = 6'h24;

    localparam [31:0] c_MASK = (P_PINS >= 32) ? 32'hFFFF_FFFF : ((32'd1 << P_PINS) - 32'd1);

    reg [31:0] r_Out, r_Dir, r_Sync1, r_Sync2, r_Last;
    reg [31:0] r_En, r_Edge, r_Pol, r_Edge_Pend;

    /* ---------- address decode ---------- */
    wire        w_In   = i_Sel;
    wire [5:0]  w_Word = {i_Addr[5:2], 2'b00};
    wire        w_We   = i_Write & i_Sel;
    wire [31:0] w_Mask = {{8{i_Byte_Enable[3]}}, {8{i_Byte_Enable[2]}},
                          {8{i_Byte_Enable[1]}}, {8{i_Byte_Enable[0]}}};
    wire [31:0] w_Bits = i_Wdata & w_Mask;

    /* ---------- interrupt detect ---------- */
    wire [31:0] w_Act     = ~(r_Sync2 ^ r_Pol);
    wire [31:0] w_Act_Old = ~(r_Last ^ r_Pol);
    wire [31:0] w_Edge_Hit = w_Act & ~w_Act_Old;
    wire [31:0] w_Pending = ((r_Edge & r_Edge_Pend) | (~r_Edge & w_Act)) & c_MASK;
    wire [31:0] w_Clear   = (w_We && w_Word == c_PEND) ? w_Bits : 32'b0;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Out       <= P_OUT_RESET & c_MASK;
            r_Dir       <= P_DIR_RESET & c_MASK;
            r_Sync1     <= 32'b0;
            r_Sync2     <= 32'b0;
            r_Last      <= 32'b0;
            r_En        <= 32'b0;
            r_Edge      <= 32'b0;
            r_Pol       <= c_MASK;
            r_Edge_Pend <= 32'b0;
        end
        else begin
            r_Sync1     <= i_GPIO_In & c_MASK;
            r_Sync2     <= r_Sync1;
            r_Last      <= r_Sync2;
            r_Edge_Pend <= ((r_Edge_Pend & ~w_Clear) | w_Edge_Hit) & c_MASK;
            if (w_We) begin
                case (w_Word)
                    c_OUT:    r_Out  <= ((r_Out & ~w_Mask) | w_Bits) & c_MASK;
                    c_SET:    r_Out  <= (r_Out | w_Bits) & c_MASK;
                    c_CLEAR:  r_Out  <= r_Out & ~w_Bits;
                    c_TOGGLE: r_Out  <= (r_Out ^ w_Bits) & c_MASK;
                    c_DIR:    r_Dir  <= ((r_Dir & ~w_Mask) | w_Bits) & c_MASK;
                    c_EN:     r_En   <= ((r_En & ~w_Mask) | w_Bits) & c_MASK;
                    c_EDGE:   r_Edge <= ((r_Edge & ~w_Mask) | w_Bits) & c_MASK;
                    c_POL:    r_Pol  <= ((r_Pol & ~w_Mask) | w_Bits) & c_MASK;
                    default:  ;
                endcase
            end
        end
    end

    /* ---------- read ---------- */
    reg [31:0] t_Rd;
    always @(*) begin
        t_Rd = 32'b0;
        if (w_In) begin
            case (w_Word)
                c_OUT, c_SET, c_CLEAR, c_TOGGLE: t_Rd = r_Out;
                c_DIR:   t_Rd = r_Dir;
                c_IN:    t_Rd = r_Sync2;
                c_EN:    t_Rd = r_En;
                c_EDGE:  t_Rd = r_Edge;
                c_POL:   t_Rd = r_Pol;
                c_PEND:  t_Rd = w_Pending;
                default: t_Rd = 32'b0;
            endcase
        end
    end

    assign o_Rdata    = t_Rd;
    assign o_GPIO_Out = r_Out;
    assign o_GPIO_OE  = r_Dir;
    assign o_IRQ_Pins = w_Pending & r_En;
    assign o_IRQ      = |(w_Pending & r_En);
endmodule
