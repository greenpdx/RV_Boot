// RVDB_DTM testbench, self-checking. RVDB_JTAG_TAP plus RVDB_DTM, driven
// over JTAG like OpenOCD does, with a fake Debug Module on the core clock.
// The fake DM is 128 registers that answer after a random number of
// clocks. TCK is 10 times slower than the core clock.
//   DTMCS value and dmireset
//   2000 random DMI writes and reads checked against a model
//   busy when the DM is slow and the debugger does not wait, sticky
//   until dmireset, then the retry works
//   SNAP reads while the core side value changes every clock, each read
//   must be one steady copy (five equal words) and later reads must move

module testbench();

reg  i_Clk = 1'b0, i_Rst = 1'b0;
reg  TCK = 1'b0, TMS = 1'b1, TDI = 1'b0;
wire TDO, TDO_En;
wire [4:0] IR;
wire CapDR, ShDR, UpDR, UpIR, TReset, DR_TDO;
wire        dmi_req;
wire [6:0]  dmi_addr;
wire [31:0] dmi_wdata;
wire [1:0]  dmi_op;
reg         dmi_ack = 1'b0;
reg  [31:0] dmi_rdata = 32'b0;
reg  [31:0] counter = 32'b0;
integer errors = 0, total = 0, k, j;

RVDB_JTAG_TAP tap (
    .i_TCK(TCK), .i_Rst(i_Rst), .i_TMS(TMS), .i_TDI(TDI), .i_DR_TDO(DR_TDO),
    .o_TDO(TDO), .o_TDO_En(TDO_En), .o_IR(IR), .o_Capture_DR(CapDR), .o_Shift_DR(ShDR),
    .o_Update_DR(UpDR), .o_Update_IR(UpIR), .o_Test_Reset(TReset)
);

RVDB_DTM #(.P_SNAP(160)) dut (
    .i_TCK(TCK), .i_TDI(TDI), .i_IR(IR), .i_Capture_DR(CapDR), .i_Shift_DR(ShDR),
    .i_Update_DR(UpDR), .i_Update_IR(UpIR), .i_Test_Reset(TReset), .o_DR_TDO(DR_TDO),
    .i_Clk(i_Clk), .i_Rst(i_Rst), .o_DMI_Req(dmi_req), .o_DMI_Addr(dmi_addr),
    .o_DMI_Wdata(dmi_wdata), .o_DMI_Op(dmi_op), .i_DMI_Ack(dmi_ack),
    .i_DMI_Rdata(dmi_rdata), .i_DMI_Resp(2'b0),
    .i_Snap({counter, counter, counter, counter, counter})
);

always #5 i_Clk = ~i_Clk;
always @(posedge i_Clk) counter <= counter + 1;

/* ---------- fake DM ---------- */
reg [31:0] dm_reg [0:127];
integer    dm_delay = 3;          /* clocks before the answer, -1 random 0 to 6 */
integer    wait_n;
reg        busy_dm = 1'b0;
reg [6:0]  a_l;
reg [31:0] d_l;
reg [1:0]  o_l;
integer    reqs = 0;
initial for (k = 0; k < 128; k = k + 1) dm_reg[k] = 32'h0;
always @(posedge i_Clk) begin
    dmi_ack <= 1'b0;
    if (dmi_req) begin
        if (busy_dm) begin errors = errors + 1; $display("ERROR second request while busy"); end
        busy_dm <= 1'b1;
        a_l = dmi_addr; d_l = dmi_wdata; o_l = dmi_op;
        wait_n = (dm_delay < 0) ? ({$random} % 7) : dm_delay;
        reqs = reqs + 1;
    end
    else if (busy_dm) begin
        if (wait_n > 0) wait_n = wait_n - 1;
        else begin
            busy_dm <= 1'b0;
            dmi_ack <= 1'b1;
            if (o_l == 2'd2) dm_reg[a_l] = d_l;
            dmi_rdata <= (o_l == 2'd1) ? dm_reg[a_l] : 32'hDEAD_0000 | a_l;
        end
    end
end

/* ---------- JTAG driver, TCK period 100 ---------- */
reg tdo_s;
task clk(input tms, input tdi);
    begin
        TMS = tms; TDI = tdi;
        #50 TCK = 1'b1;
        #50 TCK = 1'b0;
        #1 tdo_s = TDO;
    end
endtask

task idle(input integer n);
    integer i;
    begin for (i = 0; i < n; i = i + 1) clk(0, 0); end
endtask

reg [159:0] got;
task shift_ir(input [4:0] v);
    integer i;
    begin
        clk(1, 0); clk(1, 0); clk(0, 0); clk(0, 0);
        for (i = 0; i < 5; i = i + 1) clk(i == 4, v[i]);
        clk(1, 0); clk(0, 0);
    end
endtask

task shift_dr(input integer n, input [159:0] v);
    integer i;
    begin
        clk(1, 0); clk(0, 0); clk(0, 0);
        got = 0;
        for (i = 0; i < n; i = i + 1) begin
            got[i] = tdo_s;
            clk(i == n - 1, v[i]);
        end
        clk(1, 0); clk(0, 0);
    end
endtask

/* one DMI scan, op 1 read or 2 write, then idle, the result of the
   previous request comes back on the next scan */
task dmi(input [1:0] op, input [6:0] a, input [31:0] d);
    begin
        shift_dr(41, {119'b0, a, d, op});
    end
endtask

task chk(input ok, input [8*40-1:0] what);
    begin
        total = total + 1;
        if (!ok) begin errors = errors + 1; $display("ERROR %0s at %0t", what, $time); end
    end
endtask

reg [31:0] model [0:127];
reg [6:0]  ra;
reg [31:0] rd;
reg [31:0] s0, s1;
initial begin
    for (k = 0; k < 128; k = k + 1) model[k] = 32'h0;
    #1 i_Rst = 1'b1;   /* a real edge so the TCK side resets too */
    #22 i_Rst = 1'b0;
    for (k = 0; k < 6; k = k + 1) clk(1, 0);
    clk(0, 0);

    /* DTMCS */
    shift_ir(5'h10);
    shift_dr(32, 160'h0);
    chk(got[31:0] == 32'h0000_4071, "DTMCS value");

    /* random DMI traffic with enough idle */
    shift_ir(5'h11);
    dm_delay = -1;
    for (j = 0; j < 2000; j = j + 1) begin
        ra = $random;
        rd = $random;
        if ($random & 1) begin
            dmi(2'd2, ra, rd); idle(4);
            model[ra] = rd;
            dmi(2'd0, 7'd0, 32'd0);
            chk(got[1:0] == 2'd0 && got[40:34] == ra, "write status");
        end
        else begin
            dmi(2'd1, ra, 32'd0); idle(4);
            dmi(2'd0, 7'd0, 32'd0);
            chk(got[1:0] == 2'd0 && got[40:34] == ra && got[33:2] == model[ra], "read data"); if (got[33:2] != model[ra]) $display("  a=%h got=%h want=%h dm=%h op=%d", ra, got[33:2], model[ra], dm_reg[ra], got[1:0]);
        end
    end
    chk(reqs == 2000, "request count");
    for (k = 0; k < 128; k = k + 1) chk(dm_reg[k] == model[k], "DM contents");

    /* busy, the DM takes 3000 clocks (300 TCK) and the debugger does not wait */
    dm_delay = 3000;
    dmi(2'd1, 7'd5, 32'd0);
    dmi(2'd1, 7'd6, 32'd0);            /* dropped, still busy */
    chk(got[1:0] == 2'd3, "busy shown");
    dmi(2'd0, 7'd0, 32'd0);
    chk(got[1:0] == 2'd3, "sticky busy");
    idle(400);
    dmi(2'd0, 7'd0, 32'd0);
    chk(got[1:0] == 2'd3, "still sticky after the DM answers");
    shift_ir(5'h10);
    shift_dr(32, 160'h0);
    chk(got[11:10] == 2'd3, "dmistat busy");
    shift_dr(32, 160'h1_0000);        /* dmireset */
    shift_dr(32, 160'h0);
    chk(got[11:10] == 2'd0, "dmireset clears");
    shift_ir(5'h11);
    dm_delay = 2;
    dmi(2'd0, 7'd0, 32'd0);
    chk(got[1:0] == 2'd0 && got[40:34] == 7'd5 && got[33:2] == model[5], "first read finished");
    dmi(2'd1, 7'd6, 32'd0); idle(4);
    dmi(2'd0, 7'd0, 32'd0);
    chk(got[1:0] == 2'd0 && got[33:2] == model[6], "retry works");
    chk(reqs == 2002, "dropped request never reached the DM");

    /* SNAP */
    shift_ir(5'h12);
    idle(2);
    shift_dr(160, 160'h0);
    s0 = got[31:0];
    chk(got[63:32] == s0 && got[95:64] == s0 && got[127:96] == s0 && got[159:128] == s0, "SNAP one copy");
    idle(10);
    shift_dr(160, 160'h0);
    s1 = got[31:0];
    chk(got[63:32] == s1 && got[95:64] == s1 && got[127:96] == s1 && got[159:128] == s1, "SNAP one copy again");
    chk(s1 > s0, "SNAP moves on");
    for (j = 0; j < 50; j = j + 1) begin
        idle($random & 3);
        shift_dr(160, 160'h0);
        chk(got[63:32] == got[31:0] && got[159:128] == got[31:0], "SNAP steady");
    end

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
