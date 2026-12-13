// RV_EXEC testbench, self-checking
// RV_EXEC against the old RV_OPERAND_MUX, RV_ALU, RV_BRANCH_CMP and
// RV_CSR_MUX kept in tb/ref. Every ALU op code 0 to 63 with every A and
// B select and every funct3, on edge values and 300000 random cases.
// The new ALU shares one adder and one shifter, the old one did not, so
// this is the check that the sharing changed nothing. o_Target_1 must be
// bit 1 of A + B whatever the ALU op is.

module testbench();

reg  [31:0] rs1 = 0, rs2 = 0, pc = 0, mdr = 0, imm = 0, zimm = 0;
reg  [1:0]  a_sel = 0;
reg         b_sel = 0, csr_imm = 0;
reg  [5:0]  alu_op = 0;
reg  [2:0]  f3 = 0;
wire [31:0] o_Result, o_CSR_Wdata, q_A, q_B, q_Result, q_Wdata;
wire        o_Taken, q_Taken, o_T1;
wire [31:0] q_Sum = q_A + q_B;
integer     errors = 0, total = 0, n, i, j, op;
reg  [31:0] edge_v [0:15];

RV_EXEC dut (
    .i_Rs1_Data(rs1), .i_Rs2_Data(rs2), .i_PC(pc), .i_Load_Data(mdr), .i_Immediate(imm), .i_Zimm(zimm),
    .i_A_Sel(a_sel), .i_B_Sel(b_sel), .i_ALU_Op(alu_op), .i_Funct3(f3), .i_CSR_Imm(csr_imm),
    .o_Result(o_Result), .o_Target_1(o_T1), .o_Branch_Taken(o_Taken), .o_CSR_Wdata(o_CSR_Wdata)
);
REF_RV_OPERAND_MUX ref_mux (
    .i_Rs1_Data(rs1), .i_PC(pc), .i_Load_Data(mdr), .i_A_Sel(a_sel),
    .i_Rs2_Data(rs2), .i_Immediate(imm), .i_B_Sel(b_sel), .o_A(q_A), .o_B(q_B)
);
REF_RV_ALU ref_alu (.i_A(q_A), .i_B(q_B), .i_ALU_Op(alu_op), .o_Result(q_Result));
REF_RV_BRANCH_CMP ref_br (.i_Rs1_Data(rs1), .i_Rs2_Data(rs2), .i_Funct3(f3), .o_Taken(q_Taken));
REF_RV_CSR_MUX ref_csr (
    .i_Instruction(32'h0), .i_Rs1_Data(rs1), .i_Zimm(zimm), .i_CSR_Imm(csr_imm),
    .o_CSR_Addr(), .o_CSR_Op(), .o_CSR_Src_Zero(), .o_CSR_Wdata(q_Wdata)
);

task chk;
    begin
        #1;
        total = total + 1;
        if (o_Result !== q_Result || o_Taken !== q_Taken || o_CSR_Wdata !== q_Wdata || o_T1 !== q_Sum[1]) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("ERROR op %0d A %0d B %0d f3 %0d rs1 %h rs2 %h imm %h got %h %b expected %h %b",
                         alu_op, a_sel, b_sel, f3, rs1, rs2, imm, o_Result, o_Taken, q_Result, q_Taken);
        end
    end
endtask


initial begin
    edge_v[0] = 32'h0; edge_v[1] = 32'h1; edge_v[2] = 32'h2; edge_v[3] = 32'h1F; edge_v[4] = 32'h20;
    edge_v[5] = 32'h7F; edge_v[6] = 32'h80; edge_v[7] = 32'hFF; edge_v[8] = 32'h7FFF; edge_v[9] = 32'h8000;
    edge_v[10] = 32'hFFFF; edge_v[11] = 32'h7FFF_FFFF; edge_v[12] = 32'h8000_0000; edge_v[13] = 32'hFFFF_FFFF;
    edge_v[14] = 32'h00FF_00FF; edge_v[15] = 32'h1234_5678;
    /* every op on every pair of edge values, rs1 and rs2 straight in */
    for (op = 0; op < 64; op = op + 1)
        for (i = 0; i < 16; i = i + 1)
            for (j = 0; j < 16; j = j + 1) begin
                alu_op = op; a_sel = 0; b_sel = 0; rs1 = edge_v[i]; rs2 = edge_v[j]; f3 = i + j;
                pc = $random; mdr = $random; imm = $random; zimm = $random; csr_imm = j;
                chk;
            end
    /* random, with edge values mixed in */
    for (n = 0; n < 300000; n = n + 1) begin
        alu_op = $random; a_sel = $random; b_sel = $random; f3 = $random; csr_imm = $random;
        rs1 = ($random & 3) ? $random : edge_v[$random & 15];
        rs2 = ($random & 3) ? $random : edge_v[$random & 15];
        if (($random & 7) == 0) rs2 = rs1;
        pc = $random; mdr = ($random & 3) ? $random : edge_v[$random & 15];
        imm = ($random & 1) ? $random : {27'b0, $random} & 32'h3F; zimm = {27'b0, $random} & 32'h1F;
        if (n[0]) alu_op = {$random} % 37;
        chk;
    end
    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
