// RV_XICRC testbench, self-checking
// The reference is the usual byte-at-a-time CRC-16 loop (crc ^= byte << 8,
// then 8 shifts), a different form from the bit stream in the block.
// 1. The standard check "123456789" gives 0x29B1, done 9 bytes one at a
//    time, then as halves and words with lhu and lw byte order.
// 2. 3000 random cases of every width with random starting CRC.
// Each case checks the result, that o_Done is low until exactly the
// right clock, and that the result holds after. Three instances run side
// by side, the unit (a byte a clock) and the old unit REF_RV_XICRC as a
// reference with 1 and 4 bits a clock.

module testbench();

reg         i_Clk = 1'b0;
reg         i_Rst = 1'b1;
reg         i_Start = 1'b0;
reg  [31:0] i_A = 32'h0;
reg  [31:0] i_B = 32'h0;
reg  [2:0]  i_Funct3 = 3'd0;
wire [31:0] o_Result, r1_Result, r4_Result;
wire        o_Done, r1_Done, r4_Done;

integer errors = 0;
integer total  = 0;
integer n, k, c, nb;
reg [15:0] run, run_h, run_w;
reg [7:0]  msg [0:11];

RV_XICRC dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Start(i_Start), .i_A(i_A), .i_B(i_B), .i_Funct3(i_Funct3),
    .o_Result(o_Result), .o_Done(o_Done)
);
REF_RV_XICRC #(.P_BITS(1)) dut_1 (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Start(i_Start), .i_A(i_A), .i_B(i_B), .i_Funct3(i_Funct3),
    .o_Result(r1_Result), .o_Done(r1_Done)
);
REF_RV_XICRC #(.P_BITS(4)) dut_4 (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Start(i_Start), .i_A(i_A), .i_B(i_B), .i_Funct3(i_Funct3),
    .o_Result(r4_Result), .o_Done(r4_Done)
);

always #5 i_Clk = ~i_Clk;

/* ---------- reference, byte at a time ---------- */
reg [15:0] e_CRC;
task ref_byte(inout [15:0] crc, input [7:0] b);
    integer s;
    begin
        crc = crc ^ {b, 8'h00};
        for (s = 0; s < 8; s = s + 1)
            crc = crc[15] ? ({crc[14:0], 1'b0} ^ 16'h1021) : {crc[14:0], 1'b0};
    end
endtask

task reference(input [15:0] start, input [31:0] d, input [2:0] f3);
    begin
        e_CRC = start;
        ref_byte(e_CRC, d[7:0]);
        if (f3 == 3'b001 || f3 == 3'b010) ref_byte(e_CRC, d[15:8]);
        if (f3 == 3'b010) begin ref_byte(e_CRC, d[23:16]); ref_byte(e_CRC, d[31:24]); end
    end
endtask

task fail(input [8*20-1:0] what, input [31:0] got);
    begin
        errors = errors + 1;
        if (errors <= 20) $display("FAIL %0s clock %0d got %h expected %h", what, c, got, {16'b0, e_CRC});
    end
endtask

/* one crc instruction, returns the result of the default instance */
task crc_op(input [31:0] a, input [31:0] b, input [2:0] f3, output [15:0] res);
    begin
        reference(a[15:0], b, f3);
        nb = (f3 == 3'b010) ? 32 : (f3 == 3'b001) ? 16 : 8;
        @(negedge i_Clk);
        i_A = a; i_B = b; i_Funct3 = f3; i_Start = 1'b1;
        @(negedge i_Clk);
        i_Start = 1'b0; i_A = $random; i_B = $random; i_Funct3 = $random;   /* must be held inside */
        /* c counts clocks after the start clock, done after nb / P_BITS working clocks */
        for (c = 1; c <= 34; c = c + 1) begin
            total = total + 3;
            if (o_Done  !== (c > nb / 8)) fail("done, 8 bits", {31'b0, o_Done});
            if (r1_Done !== (c > nb))     fail("done, 1 bit", {31'b0, r1_Done});
            if (r4_Done !== (c > nb / 4)) fail("done, 4 bits", {31'b0, r4_Done});
            if (c > nb / 8 && o_Result  !== {16'b0, e_CRC}) fail("result, 8 bits", o_Result);
            if (c > nb     && r1_Result !== {16'b0, e_CRC}) fail("result, 1 bit", r1_Result);
            if (c > nb / 4 && r4_Result !== {16'b0, e_CRC}) fail("result, 4 bits", r4_Result);
            @(negedge i_Clk);
        end
        res = o_Result[15:0];
    end
endtask

initial begin
    msg[0] = "1"; msg[1] = "2"; msg[2] = "3"; msg[3] = "4"; msg[4] = "5";
    msg[5] = "6"; msg[6] = "7"; msg[7] = "8"; msg[8] = "9";
    #12 i_Rst = 1'b0;

    /* 1. standard check value, a byte at a time */
    run = 16'hFFFF;
    for (k = 0; k < 9; k = k + 1) crc_op({16'b0, run}, {24'b0, msg[k]}, 3'b000, run);
    total = total + 1;
    if (run !== 16'h29B1) begin errors = errors + 1; $display("FAIL check value bytes %h", run); end
    else $display("check value 123456789 byte by byte = %h", run);
    /* 8 bytes as two words (lw order), then the last byte */
    run_w = 16'hFFFF;
    crc_op({16'b0, run_w}, {msg[3], msg[2], msg[1], msg[0]}, 3'b010, run_w);
    crc_op({16'b0, run_w}, {msg[7], msg[6], msg[5], msg[4]}, 3'b010, run_w);
    crc_op({16'b0, run_w}, {24'b0, msg[8]}, 3'b000, run_w);
    total = total + 1;
    if (run_w !== 16'h29B1) begin errors = errors + 1; $display("FAIL check value words %h", run_w); end
    /* four halves (lhu order), then the last byte */
    run_h = 16'hFFFF;
    for (k = 0; k < 8; k = k + 2) crc_op({16'b0, run_h}, {16'b0, msg[k+1], msg[k]}, 3'b001, run_h);
    crc_op({16'b0, run_h}, {24'b0, msg[8]}, 3'b000, run_h);
    total = total + 1;
    if (run_h !== 16'h29B1) begin errors = errors + 1; $display("FAIL check value halves %h", run_h); end
    /* upper bits of rs1 are ignored */
    crc_op(32'hABCD_FFFF, {24'b0, msg[0]}, 3'b000, run);

    /* 2. random */
    for (n = 0; n < 3000; n = n + 1)
        crc_op($random, $random, {1'b0, $random} % 3, run);

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
