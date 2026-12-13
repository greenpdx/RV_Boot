// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RVDB_DTM
// RISC-V Debug Transport Module for JTAG (debug spec 0.13 and 1.0).
// Holds the DTMCS, DMI and SNAP data registers for RVDB_JTAG_TAP and
// carries DMI requests from the TCK clock into the core clock.
//
// DTMCS (IR 0x10), 32 bits
//   [3:0]   version 1
//   [9:4]   abits 7
//   [11:10] dmistat, 0 ok, 3 busy (sticky until dmireset)
//   [14:12] idle 4, Run-Test/Idle cycles the debugger should wait
//   write [16] dmireset    clears the sticky busy
//   write [17] dmihardreset clears the sticky busy too
//
// DMI (IR 0x11), 41 bits {address[40:34], data[33:2], op[1:0]}
//   shift in  op 0 nothing, 1 read, 2 write
//   shift out the address and data of the last finished request, op 0 ok,
//             or op 3 when the last request was still busy or sticky
//   A new request starts on Update-DR when no request is in flight and
//   dmistat is 0. If one is still in flight the request is dropped and
//   dmistat goes busy, the debugger then waits longer (dmireset, retry).
//
// SNAP (IR 0x12), P_SNAP bits (48 in the chip), the scan-set view, read only
//   Capture-DR loads i_Snap as frozen in the core clock. A new freeze is
//   asked for when SNAP is selected (Update-IR) and after each Update-DR,
//   so every read shows a fresh copy taken while the core runs.
//
// Clock crossing, toggle handshake
//   TCK side flips r_Req_Tgl, holding address, data and op steady.
//   Clock side sees the flip after two flops, pulses o_DMI_Req for one
//   clock and waits for i_DMI_Ack, keeps the answer and flips r_Ack_Tgl.
//   TCK side sees that after two TCK flops. Data on the far side is only
//   read after the toggle arrives, so it is always steady.
//   TCK must be at least 4 times slower than i_Clk for SNAP, DMI works at
//   any ratio and reports busy when it needs more time.

module RVDB_DTM #(
    parameter P_SNAP = 48
) (
    /* TCK side */
    input              i_TCK,
    input              i_TDI,
    input      [4:0]   i_IR,
    input              i_Capture_DR,
    input              i_Shift_DR,
    input              i_Update_DR,
    input              i_Update_IR,
    input              i_Test_Reset,
    output             o_DR_TDO,
    /* core clock side */
    input              i_Clk,
    input              i_Rst,
    output reg         o_DMI_Req,
    output     [6:0]   o_DMI_Addr,
    output     [31:0]  o_DMI_Wdata,
    output     [1:0]   o_DMI_Op,
    input              i_DMI_Ack,
    input      [31:0]  i_DMI_Rdata,
    input      [1:0]   i_DMI_Resp,
    input      [P_SNAP-1:0] i_Snap
);
    localparam [4:0] I_DTMCS = 5'h10, I_DMI = 5'h11, I_SNAP = 5'h12;

    /* ---------- TCK side ---------- */
    reg  [40:0]  r_Shift;
    reg  [P_SNAP-1:0] r_Snap_Shift;
    reg  [6:0]   r_Addr;
    reg  [31:0]  r_Wdata;
    reg  [1:0]   r_Op;
    reg          r_Req_Tgl;
    reg  [1:0]   r_Ack_Sync;
    reg          r_Sticky;
    reg          r_Snap_Tgl;

    /* clock side registers read by TCK side only when steady */
    reg  [31:0]  r_Rdata;
    reg  [1:0]   r_Resp;
    reg          r_Ack_Tgl;
    reg  [P_SNAP-1:0] r_Snap;

    wire w_Busy  = (r_Req_Tgl != r_Ack_Sync[1]);
    wire w_DTMCS = (i_IR == I_DTMCS);
    wire w_DMI   = (i_IR == I_DMI);
    wire w_SNAP  = (i_IR == I_SNAP);
    wire [31:0] w_Dtmcs_Rd = {17'b0, 3'd4, (r_Sticky ? 2'd3 : 2'd0), 6'd7, 4'd1};
    wire [1:0]  w_Op_Rd    = (r_Sticky || w_Busy) ? 2'd3 : ((r_Resp == 2'd0) ? 2'd0 : 2'd2);

    always @(posedge i_TCK or posedge i_Rst) begin
        if (i_Rst) begin
            r_Shift      <= 41'b0;
            r_Snap_Shift <= {P_SNAP{1'b0}};
            r_Addr       <= 7'b0;
            r_Wdata      <= 32'b0;
            r_Op         <= 2'b0;
            r_Req_Tgl    <= 1'b0;
            r_Ack_Sync   <= 2'b0;
            r_Sticky     <= 1'b0;
            r_Snap_Tgl   <= 1'b0;
        end
        else begin
            r_Ack_Sync <= {r_Ack_Sync[0], r_Ack_Tgl};
            if (i_Test_Reset) r_Sticky <= 1'b0;

            if (i_Capture_DR) begin
                if (w_DTMCS) r_Shift <= {9'b0, w_Dtmcs_Rd};
                if (w_DMI)   r_Shift <= {r_Addr, r_Rdata, w_Op_Rd};
                if (w_SNAP)  r_Snap_Shift <= r_Snap;
            end
            if (i_Shift_DR) begin
                if (w_DTMCS) r_Shift <= {9'b0, i_TDI, r_Shift[31:1]};
                if (w_DMI)   r_Shift <= {i_TDI, r_Shift[40:1]};
                if (w_SNAP)  r_Snap_Shift <= {i_TDI, r_Snap_Shift[P_SNAP-1:1]};
            end
            if (i_Update_DR) begin
                if (w_DTMCS && (r_Shift[16] || r_Shift[17])) r_Sticky <= 1'b0;
                if (w_DMI && (r_Shift[1:0] == 2'd1 || r_Shift[1:0] == 2'd2)) begin
                    if (w_Busy || r_Sticky) r_Sticky <= 1'b1;
                    else begin
                        r_Addr    <= r_Shift[40:34];
                        r_Wdata   <= r_Shift[33:2];
                        r_Op      <= r_Shift[1:0];
                        r_Req_Tgl <= ~r_Req_Tgl;
                    end
                end
                if (w_SNAP) r_Snap_Tgl <= ~r_Snap_Tgl;
            end
            if (i_Update_IR) r_Snap_Tgl <= ~r_Snap_Tgl;
        end
    end

    assign o_DR_TDO = w_SNAP ? r_Snap_Shift[0] : r_Shift[0];

    /* ---------- core clock side ---------- */
    reg [2:0] r_Req_Sync;
    reg [2:0] r_Snap_Sync;
    reg       r_Wait;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Req_Sync  <= 3'b0;
            r_Snap_Sync <= 3'b0;
            r_Wait      <= 1'b0;
            o_DMI_Req   <= 1'b0;
            r_Rdata     <= 32'b0;
            r_Resp      <= 2'b0;
            r_Ack_Tgl   <= 1'b0;
            r_Snap      <= {P_SNAP{1'b0}};
        end
        else begin
            r_Req_Sync  <= {r_Req_Sync[1:0], r_Req_Tgl};
            r_Snap_Sync <= {r_Snap_Sync[1:0], r_Snap_Tgl};
            o_DMI_Req   <= 1'b0;
            if (r_Req_Sync[2] != r_Req_Sync[1]) begin
                o_DMI_Req <= 1'b1;
                r_Wait    <= 1'b1;
            end
            if (r_Wait && i_DMI_Ack) begin
                r_Wait    <= 1'b0;
                r_Rdata   <= i_DMI_Rdata;
                r_Resp    <= i_DMI_Resp;
                r_Ack_Tgl <= ~r_Ack_Tgl;
            end
            if (r_Snap_Sync[2] != r_Snap_Sync[1]) r_Snap <= i_Snap;
        end
    end

    assign o_DMI_Addr  = r_Addr;
    assign o_DMI_Wdata = r_Wdata;
    assign o_DMI_Op    = r_Op;

endmodule
