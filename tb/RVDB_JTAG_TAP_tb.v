// RVDB_JTAG_TAP testbench, self-checking.
// A JTAG driver like OpenOCD walks the TAP. It checks the IDCODE after
// reset, the IR capture value 01, BYPASS as a one bit delay, every state
// change against a model of the 16 state machine for random TMS, and an
// outside 41 bit register (like DMI) with capture, shift and update.

module testbench();

reg        TCK = 1'b0, TMS = 1'b1, TDI = 1'b0, i_Rst = 1'b0;
wire       TDO, TDO_En;
wire [4:0] IR;
wire       CapDR, ShDR, UpDR, UpIR, TReset;
reg  [40:0] ext;            /* outside register, like DMI */
reg  [40:0] ext_upd;
integer    n_upd = 0;
integer    errors = 0, total = 0, k;

RVDB_JTAG_TAP #(.P_IDCODE(32'h1525_6001)) dut (
    .i_TCK(TCK), .i_Rst(i_Rst), .i_TMS(TMS), .i_TDI(TDI), .i_DR_TDO(ext[0]),
    .o_TDO(TDO), .o_TDO_En(TDO_En), .o_IR(IR),
    .o_Capture_DR(CapDR), .o_Shift_DR(ShDR), .o_Update_DR(UpDR), .o_Update_IR(UpIR), .o_Test_Reset(TReset)
);

/* the outside register, selected when IR is 0x11 */
always @(posedge TCK) begin
    if (IR == 5'h11) begin
        if (CapDR) ext <= 41'h0AB_CDEF_0123;
        if (ShDR)  ext <= {TDI, ext[40:1]};
        if (UpDR)  begin ext_upd <= ext; n_upd = n_upd + 1; end
    end
end

task chk(input ok, input [8*40-1:0] what);
    begin
        total = total + 1;
        if (!ok) begin errors = errors + 1; $display("ERROR %0s", what); end
    end
endtask

/* one TCK, TMS and TDI set before the rising edge, TDO read after the
   falling edge before the next rising edge, like a real probe */
reg tdo_s;
task clk(input tms, input tdi);
    begin
        TMS = tms; TDI = tdi;
        #5 TCK = 1'b1;
        #5 TCK = 1'b0;
        #1 tdo_s = TDO;
    end
endtask

task reset_tap;
    begin
        for (k = 0; k < 6; k = k + 1) clk(1, 0);
        clk(0, 0);                                     /* Run-Test/Idle */
    end
endtask

/* from Run-Test/Idle, shift n bits of IR, back to Run-Test/Idle */
reg [63:0] got;
task shift_ir(input [4:0] v);
    integer i;
    begin
        clk(1, 0); clk(1, 0); clk(0, 0); clk(0, 0);    /* Sel-DR, Sel-IR, Capture-IR, Shift-IR */
        got = 0;
        for (i = 0; i < 5; i = i + 1) begin
            got[i] = tdo_s;
            clk(i == 4, v[i]);
        end
        clk(1, 0); clk(0, 0);                          /* Update-IR, Run-Test/Idle */
    end
endtask

task shift_dr(input integer n, input [63:0] v);
    integer i;
    begin
        clk(1, 0); clk(0, 0); clk(0, 0);               /* Sel-DR, Capture-DR, Shift-DR */
        got = 0;
        for (i = 0; i < n; i = i + 1) begin
            got[i] = tdo_s;
            clk(i == n - 1, v[i]);
        end
        clk(1, 0); clk(0, 0);
    end
endtask

/* model of the TAP state machine */
reg [3:0] m;
task nxt(input [3:0] s, input t, output [3:0] o);
    begin
        case (s)
            0: o = t ? 0 : 1;    1: o = t ? 2 : 1;
            2: o = t ? 9 : 3;    3: o = t ? 5 : 4;
            4: o = t ? 5 : 4;    5: o = t ? 8 : 6;
            6: o = t ? 7 : 6;    7: o = t ? 8 : 4;
            8: o = t ? 2 : 1;    9: o = t ? 0 : 10;
            10: o = t ? 12 : 11; 11: o = t ? 12 : 11;
            12: o = t ? 15 : 13; 13: o = t ? 14 : 13;
            14: o = t ? 15 : 11; default: o = t ? 2 : 1;
        endcase
    end
endtask

integer r;
initial begin
    #1 i_Rst = 1'b1;
    #2 i_Rst = 1'b0;
    reset_tap;
    chk(IR == 5'h01, "IR is IDCODE after reset");

    /* IDCODE straight after reset, no IR scan */
    shift_dr(32, 64'h0);
    chk(got[31:0] == 32'h1525_6001, "IDCODE value");

    /* IR capture shows 01 in the low bits */
    shift_ir(5'h1F);
    chk(got[1:0] == 2'b01, "IR capture 01");
    chk(IR == 5'h1F, "IR now BYPASS");

    /* BYPASS, one bit delay, first bit out is 0 */
    shift_dr(16, 64'hA5C3);
    chk(got[0] == 1'b0 && got[15:1] == 15'h25C3, "BYPASS one bit delay");

    /* unknown IR also acts as BYPASS */
    shift_ir(5'h05);
    shift_dr(8, 64'h81);
    chk(got[0] == 1'b0 && got[7:1] == 7'h01, "unknown IR is BYPASS");

    /* outside 41 bit register */
    shift_ir(5'h11);
    chk(IR == 5'h11, "IR DMI");
    shift_dr(41, 64'h155_5555_AAAA);
    chk(got[40:0] == 41'h0AB_CDEF_0123, "outside capture value");
    chk(ext_upd == 41'h155_5555_AAAA, "outside update value");
    chk(n_upd == 1, "one update");

    /* Pause-DR in the middle keeps the bits */
    clk(1, 0); clk(0, 0); clk(0, 0);                       /* Capture, Shift */
    got = 0;
    for (k = 0; k < 20; k = k + 1) begin got[k] = tdo_s; clk(k == 19, k[0]); end
    clk(0, 0); clk(0, 0);                                  /* Pause-DR twice */
    clk(1, 0); clk(0, 0);                                  /* Exit2-DR, Shift-DR */
    for (k = 20; k < 41; k = k + 1) begin got[k] = tdo_s; clk(k == 40, k[0]); end
    clk(1, 0); clk(0, 0);
    chk(got[40:0] == 41'h0AB_CDEF_0123, "capture across Pause-DR");
    chk(ext_upd == 41'h0AA_AAAA_AAAA, "update across Pause-DR");

    /* 5 TMS high resets to IDCODE from anywhere */
    shift_ir(5'h11);
    clk(1, 0); clk(0, 0); clk(0, 0);                       /* into Shift-DR */
    for (k = 0; k < 5; k = k + 1) clk(1, 0);
    chk(TReset && IR == 5'h01, "5 TMS high reset");
    clk(0, 0);

    /* random TMS walk, state checked against the model */
    m = 1;
    for (r = 0; r < 20000; r = r + 1) begin
        clk($random & 1, $random & 1);
        nxt(m, TMS, m);
        chk(dut.r_State == m, "state walk");
        chk(CapDR == (m == 3) && ShDR == (m == 4) && UpDR == (m == 8) && UpIR == (m == 15) && TReset == (m == 0), "strobes");
    end

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
