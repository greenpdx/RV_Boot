// RV_IMUL testbench, self-checking
// The reference is a plain 64-bit product of the extended operands, a
// different method from Booth. Edge values (0, 1, -1, smallest and
// largest signed, 0x8000_0001, 0xFFFF_0000) for every pair and every op,
// then 3000 random cases. Each case checks the result, that o_Done is
// low until exactly the last clock, and that the result holds after.
// Three instances run side by side, P_DIGITS 2 (9 clocks), 1 (18 clocks)
// and 3 (6 clocks).

module testbench();

reg         i_Clk = 1'b0;
reg         i_Rst = 1'b1;
reg         i_Start = 1'b0;
reg  [31:0] i_A = 32'h0;
reg  [31:0] i_B = 32'h0;
reg  [2:0]  i_Funct3 = 3'd0;
wire [31:0] o_Result, r1_Result, r3_Result;
wire        o_Done, r1_Done, r3_Done;

integer errors = 0;
integer total  = 0;
integer n, i, j, f, c;
reg [31:0] edge_val [0:7];

RV_IMUL dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Start(i_Start), .i_A(i_A), .i_B(i_B), .i_Funct3(i_Funct3),
    .o_Result(o_Result), .o_Done(o_Done)
);
RV_IMUL #(.P_DIGITS(1)) dut_1 (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Start(i_Start), .i_A(i_A), .i_B(i_B), .i_Funct3(i_Funct3),
    .o_Result(r1_Result), .o_Done(r1_Done)
);
RV_IMUL #(.P_DIGITS(3)) dut_3 (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Start(i_Start), .i_A(i_A), .i_B(i_B), .i_Funct3(i_Funct3),
    .o_Result(r3_Result), .o_Done(r3_Done)
);

always #5 i_Clk = ~i_Clk;

/* ---------- reference ---------- */
reg [63:0] e_Prod;
reg [31:0] e_Res;
task reference(input [31:0] a, input [31:0] b, input [2:0] op);
    reg signed [64:0] sa, sb;
    begin
        sa = (op[1:0] == 2'b11) ? {33'b0, a} : {{33{a[31]}}, a};               /* MULHU: a unsigned */
        sb = (op[1:0] == 2'b01) ? {{33{b[31]}}, b} : {33'b0, b};               /* only MULH: b signed */
        if (op[1:0] == 2'b00) begin sa = {33'b0, a}; sb = {33'b0, b}; end      /* MUL: low bits, any sign */
        e_Prod = sa * sb;
        e_Res  = (op[1:0] == 2'b00) ? e_Prod[31:0] : e_Prod[63:32];
    end
endtask

task fail(input [8*24-1:0] what, input [31:0] got);
    begin
        errors = errors + 1;
        if (errors <= 20)
            $display("FAIL %0s clock %0d got %h expected %h", what, c, got, e_Res);
    end
endtask

/* one multiply: start for one clock, then watch o_Done for 20 clocks */
task mul(input [31:0] a, input [31:0] b, input [2:0] op);
    begin
        reference(a, b, op);
        @(negedge i_Clk);
        i_A = a; i_B = b; i_Funct3 = op; i_Start = 1'b1;
        @(negedge i_Clk);
        i_Start = 1'b0; i_A = $random; i_B = $random; i_Funct3 = $random;   /* operands must be held inside */
        /* c counts clocks after the start clock, o_Done is high after N working clocks */
        for (c = 1; c <= 21; c = c + 1) begin
            total = total + 3;
            if (o_Done  !== (c > 9))  fail("done, 2 digits", {31'b0, o_Done});
            if (r1_Done !== (c > 18)) fail("done, 1 digit", {31'b0, r1_Done});
            if (r3_Done !== (c > 6))  fail("done, 3 digits", {31'b0, r3_Done});
            if (c > 9  && o_Result  !== e_Res) fail("result, 2 digits", o_Result);
            if (c > 18 && r1_Result !== e_Res) fail("result, 1 digit", r1_Result);
            if (c > 6  && r3_Result !== e_Res) fail("result, 3 digits", r3_Result);
            @(negedge i_Clk);
        end
    end
endtask

initial begin
    edge_val[0] = 32'h0000_0000; edge_val[1] = 32'h0000_0001; edge_val[2] = 32'hFFFF_FFFF;
    edge_val[3] = 32'h8000_0000; edge_val[4] = 32'h7FFF_FFFF; edge_val[5] = 32'h8000_0001;
    edge_val[6] = 32'hFFFF_0000; edge_val[7] = 32'h0001_2345;
    #12 i_Rst = 1'b0;

    for (f = 0; f < 4; f = f + 1)
        for (i = 0; i < 8; i = i + 1)
            for (j = 0; j < 8; j = j + 1)
                mul(edge_val[i], edge_val[j], f);

    for (n = 0; n < 3000; n = n + 1)
        mul($random, $random, $random);

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
