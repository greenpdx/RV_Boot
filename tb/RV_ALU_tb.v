// RV_ALU testbench, compact and self-checking
// The reference model below is written a different way from the ALU
// (shifts done one bit at a time, compares done with sign bits), so a
// mistake in one is unlikely to be repeated in the other.
// Every op is tested on all pairs of 14 edge values plus 500 random pairs.
// Covers RV32I, the AMO ops and the B extension (Zba, Zbb, Zbs).

module testbench();

reg  [31:0] i_A = 0;
reg  [31:0] i_B = 0;
reg  [5:0]  i_ALU_Op = 6'h3F;   // starts on an unused op so the first check is a real change
wire [31:0] o_Result;

integer errors = 0;
integer total  = 0;
integer op, i, j, n;
reg [31:0] edge_val [0:13];

RV_ALU dut (
    .i_A(i_A),
    .i_B(i_B),
    .i_ALU_Op(i_ALU_Op),
    .o_Result(o_Result)
);

/* Reference model */
function [31:0] ref_alu(input [5:0] f_op, input [31:0] a, input [31:0] b);
    reg [31:0] r;
    integer s;
    begin
        case (f_op)
            6'd0: ref_alu = a + b;
            6'd1: ref_alu = a + (~b) + 32'd1;
            6'd2: ref_alu = a & b;
            6'd3: ref_alu = a | b;
            6'd4: ref_alu = a ^ b;
            6'd5: begin r = a; for (s = 0; s < b[4:0]; s = s + 1) r = {r[30:0], 1'b0};  ref_alu = r; end
            6'd6: begin r = a; for (s = 0; s < b[4:0]; s = s + 1) r = {1'b0, r[31:1]};  ref_alu = r; end
            6'd7: begin r = a; for (s = 0; s < b[4:0]; s = s + 1) r = {r[31], r[31:1]}; ref_alu = r; end
            6'd8: ref_alu = (a[31] != b[31]) ? {31'b0, a[31]} : {31'b0, (a < b)};
            6'd9: ref_alu = {31'b0, (a < b)};
            6'd12: ref_alu = b;
            6'd16: ref_alu = ((a[31] != b[31]) ? a[31] : (a < b)) ? a : b;
            6'd17: ref_alu = ((a[31] != b[31]) ? a[31] : (a < b)) ? b : a;
            6'd18: ref_alu = (a < b) ? a : b;
            6'd19: ref_alu = (a < b) ? b : a;
            6'd13: ref_alu = a & (b ^ 32'hFFFFFFFF);
            6'd14: ref_alu = a | (b ^ 32'hFFFFFFFF);
            6'd15: ref_alu = (a ^ b) ^ 32'hFFFFFFFF;
            6'd20: begin r = a; for (s = 0; s < b[4:0]; s = s + 1) r = {r[30:0], r[31]}; ref_alu = r; end
            6'd21: begin r = a; for (s = 0; s < b[4:0]; s = s + 1) r = {r[0], r[31:1]};  ref_alu = r; end
            6'd22: ref_alu = a[7]  ? (a | 32'hFFFFFF00) : (a & 32'h000000FF);
            6'd23: ref_alu = a[15] ? (a | 32'hFFFF0000) : (a & 32'h0000FFFF);
            6'd24: ref_alu = a & 32'h0000FFFF;
            6'd25: begin for (s = 0; s < 4; s = s + 1) r[8*s +: 8] = a[8*(3-s) +: 8]; ref_alu = r; end
            6'd26: begin for (s = 0; s < 4; s = s + 1) r[8*s +: 8] = (a[8*s +: 8] != 0) ? 8'hFF : 8'h00; ref_alu = r; end
            6'd27: ref_alu = a + a + b;
            6'd28: ref_alu = a * 4 + b;
            6'd29: ref_alu = a * 8 + b;
            6'd30: begin r = a; r[b[4:0]] = 1'b1;  ref_alu = r; end
            6'd31: begin r = a; r[b[4:0]] = 1'b0;  ref_alu = r; end
            6'd32: begin r = a; r[b[4:0]] = ~r[b[4:0]]; ref_alu = r; end
            6'd33: ref_alu = {31'b0, a[b[4:0]]};
            6'd34: begin r = 32; for (s = 0; s < 32; s = s + 1) if (a[s]) r = 31 - s; ref_alu = r; end
            6'd35: begin r = 32; for (s = 31; s >= 0; s = s - 1) if (a[s]) r = s; ref_alu = r; end
            6'd36: begin r = 0; for (s = 0; s < 32; s = s + 1) r = r + a[s]; ref_alu = r; end
            default: ref_alu = 32'b0;
        endcase
    end
endfunction

task check(input [5:0] t_op, input [31:0] a, input [31:0] b);
    reg [31:0] exp;
    begin
        i_ALU_Op = t_op; i_A = a; i_B = b;
        #1;
        exp = ref_alu(t_op, a, b);
        total = total + 1;
        if (o_Result !== exp) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("FAIL op=%0d A=%h B=%h got %h expected %h", t_op, a, b, o_Result, exp);
        end
    end
endtask

initial begin
    edge_val[0]  = 32'h00000000;  edge_val[1]  = 32'h00000001;
    edge_val[2]  = 32'h00000002;  edge_val[3]  = 32'h0000001F;
    edge_val[4]  = 32'h00000020;  edge_val[5]  = 32'h00000021;
    edge_val[6]  = 32'h7FFFFFFF;  edge_val[7]  = 32'h80000000;
    edge_val[8]  = 32'h80000001;  edge_val[9]  = 32'hFFFFFFFF;
    edge_val[10] = 32'hFFFFFFFE;  edge_val[11] = 32'h55555555;
    edge_val[12] = 32'hAAAAAAAA;  edge_val[13] = 32'h12345678;

    /* A few hand-checked results first, so the reference itself is checked */
    i_ALU_Op = 6'd7; i_A = 32'h80000000; i_B = 32'd4;  #1;
    if (o_Result !== 32'hF8000000) begin errors = errors + 1; $display("FAIL SRA 80000000>>>4 = %h", o_Result); end
    i_ALU_Op = 6'd8; i_A = 32'hFFFFFFFF; i_B = 32'd1;  #1;
    if (o_Result !== 32'd1)        begin errors = errors + 1; $display("FAIL SLT -1<1 = %h", o_Result); end
    i_ALU_Op = 6'd9; i_A = 32'hFFFFFFFF; i_B = 32'd1;  #1;
    if (o_Result !== 32'd0)        begin errors = errors + 1; $display("FAIL SLTU FFFFFFFF<1 = %h", o_Result); end
    i_ALU_Op = 6'd5; i_A = 32'd1; i_B = 32'd33; #1;
    if (o_Result !== 32'd2)        begin errors = errors + 1; $display("FAIL SLL 1<<33 must shift by 1 = %h", o_Result); end
    total = total + 4;

    /* Edge values, every pair, every op including unused codes */
    for (op = 0; op < 64; op = op + 1)
        for (i = 0; i < 14; i = i + 1)
            for (j = 0; j < 14; j = j + 1)
                check(op, edge_val[i], edge_val[j]);

    /* Random pairs */
    for (op = 0; op < 37; op = op + 1)
        for (n = 0; n < 500; n = n + 1)
            check(op, $random, $random);

    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

initial begin
    $dumpfile("testbench.vcd");
    $dumpvars(0, testbench);
end

endmodule
