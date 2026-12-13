// RV_WDT
// Watchdog, memory mapped, IO slot 7 (0x1000_7000), IRQ line 5.
//
//   + 0x00   CTRL   0 EN      write 1 starts it, then it stays on until a
//                             reset (writing 0 does nothing)
//                   1 LOCK    write 1, sticky: LOAD and WARNIE no longer change
//                   2 WARNIE  interrupt when WARN is set
//                   8 WARN    read, the count went below LOAD / 4 since the
//                             last kick; write 1 clears
//                   9 BIT     read, the last reset was this watchdog; write 1
//                             clears. Survives the reset it made, cleared by
//                             the reset pin.
//   + 0x04   LOAD   [31:0] timeout in ticks of 2^P_PRE clocks (1024 by
//                   default, so the reset 39,063 is about 0.2 s at 200 MHz).
//                   Ignored once LOCK is set.
//   + 0x08   KICK   write 0xA5, then 0x5A as the next KICK write: COUNT
//                   goes back to LOAD, WARN clears. Any other value, or
//                   0x5A first, restarts the sequence. Reads 0.
//   + 0x0C   COUNT  read, ticks left
//
// While EN is set COUNT goes down once a tick. When it is 0 at a tick the
// watchdog bites: o_Reset is high for 16 clocks, which RV_SOC adds to its
// reset, so the chip restarts the program in the code SRAM (the SPI
// loader does not load it again; only the reset pin does). The bite
// clears EN and sets BIT. This block itself is reset only by i_Rst (the reset pin through
// RV_CHIP), never by its own o_Reset or by ndmreset, so BIT is still there
// for the program to read after the restart.
//
// i_Sel comes from RV_IO_DECODE, slot 7. i_Addr is the byte offset inside
// it. Reads give 0 while i_Sel is low. Writes take whole words.

module RV_WDT #(
    parameter        P_PRE  = 10,
    parameter [31:0] P_LOAD = 32'd39063
) (
    input             i_Clk,
    input             i_Rst,
    input             i_Sel,
    input      [3:0]  i_Addr,
    input      [31:0] i_Wdata,
    input             i_Write,
    output reg [31:0] o_Rdata,
    output            o_IRQ,
    output            o_Reset
);
    localparam [3:0] c_CTRL = 4'h0, c_LOAD = 4'h4, c_KICK = 4'h8, c_COUNT = 4'hC;

    reg              r_En, r_Lock, r_Warn_Ie, r_Warn, r_Bit, r_Half;
    reg [31:0]       r_Load, r_Count;
    reg [P_PRE-1:0]  r_Pre;
    reg [4:0]        r_Bite;       // clocks of o_Reset left

    wire w_Wr   = i_Sel && i_Write;
    wire w_Tick = r_En && (r_Pre == {P_PRE{1'b1}});
    wire w_Kick = w_Wr && (i_Addr == c_KICK) && r_Half && (i_Wdata[7:0] == 8'h5A);

    always @(posedge i_Clk) begin
        if (i_Rst) begin
            r_En <= 1'b0; r_Lock <= 1'b0; r_Warn_Ie <= 1'b0; r_Warn <= 1'b0; r_Bit <= 1'b0;
            r_Half <= 1'b0; r_Load <= P_LOAD; r_Count <= P_LOAD; r_Pre <= {P_PRE{1'b0}};
            r_Bite <= 5'd0;
        end else begin
            if (r_Bite != 5'd0) r_Bite <= r_Bite - 5'd1;
            r_Pre <= r_En ? r_Pre + 1'b1 : {P_PRE{1'b0}};

            /* the count; a kick in the same clock wins */
            if (w_Kick) begin
                r_Count <= r_Load;
                r_Warn  <= 1'b0;
            end else if (w_Tick) begin
                if (r_Count == 32'd0) begin
                    r_Bite  <= 5'd16;
                    r_En    <= 1'b0;
                    r_Bit   <= 1'b1;
                    r_Count <= r_Load;
                end else begin
                    r_Count <= r_Count - 32'd1;
                    if (r_Count - 32'd1 < (r_Load >> 2)) r_Warn <= 1'b1;
                end
            end

            if (w_Wr) begin
                case (i_Addr)
                    c_CTRL: begin
                        if (i_Wdata[0] && r_Bite == 5'd0) begin
                            if (!r_En) r_Count <= r_Load;
                            r_En <= 1'b1;
                        end
                        if (i_Wdata[1]) r_Lock <= 1'b1;
                        if (!r_Lock)    r_Warn_Ie <= i_Wdata[2];
                        if (i_Wdata[8]) r_Warn <= 1'b0;
                        if (i_Wdata[9]) r_Bit  <= 1'b0;
                    end
                    c_LOAD: if (!r_Lock) r_Load <= i_Wdata;
                    c_KICK: r_Half <= (i_Wdata[7:0] == 8'hA5);
                    default: ;
                endcase
            end
        end
    end

    always @(*) begin
        o_Rdata = 32'b0;
        if (i_Sel) begin
            case (i_Addr)
                c_CTRL:  o_Rdata = {22'b0, r_Bit, r_Warn, 5'b0, r_Warn_Ie, r_Lock, r_En};
                c_LOAD:  o_Rdata = r_Load;
                c_COUNT: o_Rdata = r_Count;
                default: o_Rdata = 32'b0;
            endcase
        end
    end

    assign o_IRQ   = r_Warn_Ie && r_Warn;
    assign o_Reset = (r_Bite != 5'd0);
endmodule
