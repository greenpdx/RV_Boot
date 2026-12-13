// RV_MEM testbench, self-checking
// 200000 random clocks. The address register is checked against a model
// (ALU result or rs1 on i_Addr_Load) and the address select against the
// PC, the register and PC + 4. The store lanes, byte enables, load
// extend, load register and misaligned flags are checked against the
// old RV_LSU, and the reservation against the old RV_ATOMIC (both in
// tb/ref), each fed with the address from the register. Then directed
// LR and SC cases and the AMO store data.

module testbench();

reg         i_Clk = 1'b0, i_Rst = 1'b1;
reg  [31:0] pc = 0, alu = 0, rs1 = 0, rs2 = 0, rdata = 0;
reg  [2:0]  f3 = 0;
reg  [1:0]  sel = 0;
reg         load = 0, use_rs1 = 0, acc_r = 0, acc_w = 0, latch = 0, amo = 0, lr = 0, sc = 0, clr = 0;
wire [31:0] o_Addr, o_Wdata, o_Load, o_SC_Result, q_Wdata, q_Load, q_SC_Result;
wire [3:0]  o_BE, q_BE;
wire        o_MisL, o_MisS, o_SC_Ok, q_MisL, q_MisS, q_SC_Ok;
reg  [31:0] m_Addr = 32'h0;
integer     errors = 0, total = 0, n;

always #5 i_Clk = ~i_Clk;

RV_MEM dut (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_PC(pc), .i_PC_Plus_4(pc + 32'd4), .i_ALU_Result(alu),
    .i_Rs1_Data(rs1), .i_Rs2_Data(rs2), .i_Funct3(f3), .i_Addr_Sel(sel), .i_Addr_Load(load),
    .i_Addr_Rs1(use_rs1), .i_Access_R(acc_r), .i_Access_W(acc_w), .i_Load_Latch(latch),
    .i_Store_AMO(amo), .i_Mem_Read_Data(rdata), .i_LR_Set(lr), .i_SC_Done(sc), .i_Res_Clear(clr),
    .o_Mem_Addr(o_Addr), .o_Mem_Write_Data(o_Wdata), .o_Byte_Enable(o_BE), .o_Load_Data(o_Load),
    .o_Misaligned_Load(o_MisL), .o_Misaligned_Store(o_MisS), .o_SC_Ok(o_SC_Ok), .o_SC_Result(o_SC_Result)
);
REF_RV_LSU ref_lsu (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Addr(m_Addr), .i_Funct3(f3), .i_Store_Data(amo ? alu : rs2),
    .i_Mem_Read_Data(rdata), .i_Mem_Read(acc_r), .i_Mem_Write(acc_w), .i_Load_Latch(latch),
    .o_Mem_Write_Data(q_Wdata), .o_Byte_Enable(q_BE), .o_Mem_Write(), .o_Load_Data(q_Load),
    .o_Misaligned_Load(q_MisL), .o_Misaligned_Store(q_MisS)
);
REF_RV_ATOMIC ref_atom (
    .i_Clk(i_Clk), .i_Rst(i_Rst), .i_Addr(m_Addr), .i_LR_Set(lr), .i_SC_Done(sc), .i_Clear(clr),
    .o_SC_Ok(q_SC_Ok), .o_SC_Result(q_SC_Result)
);

task chk(input ok, input [8*32-1:0] what);
    begin
        total = total + 1;
        if (!ok) begin
            errors = errors + 1;
            if (errors <= 20) $display("ERROR %0s at %0t", what, $time);
        end
    end
endtask

task compare;
    begin
        #1;
        chk(o_Addr === ((sel == 2'd1) ? m_Addr : (sel == 2'd3) ? pc + 32'd4 : pc), "address select");
        chk(o_Wdata === q_Wdata && o_BE === q_BE, "store lanes and byte enables");
        chk(o_Load === q_Load, "load register");
        chk(o_MisL === q_MisL && o_MisS === q_MisS, "misaligned");
        chk(o_SC_Ok === q_SC_Ok && o_SC_Result === q_SC_Result, "reservation");
    end
endtask

/* model of the address register */
always @(posedge i_Clk) if (load) m_Addr <= use_rs1 ? rs1 : alu;

task tick;
    begin
        @(posedge i_Clk); #1;
    end
endtask

initial begin
    #12 i_Rst = 1'b0;
    for (n = 0; n < 200000; n = n + 1) begin
        @(negedge i_Clk);
        pc = $random; alu = $random; rs1 = $random; rs2 = $random; rdata = $random;
        f3 = $random; sel = $random; load = (($random & 3) == 0); use_rs1 = $random;
        acc_r = $random; acc_w = $random; latch = $random; amo = $random;
        lr = (($random & 7) == 0); sc = (($random & 15) == 0); clr = (($random & 31) == 0);
        if (n[0] && load) alu = {m_Addr[31:2], alu[1:0]};        /* come back to the reserved word */
        compare;
        tick;
        compare;
    end
    /* directed, LR then SC */
    @(negedge i_Clk); lr = 0; sc = 0; clr = 1; load = 0; tick;
    @(negedge i_Clk); clr = 0; load = 1; use_rs1 = 0; alu = 32'h0001_0040; tick;
    @(negedge i_Clk); load = 0; #1 chk(!o_SC_Ok && o_SC_Result === 32'h1, "no reservation yet");
    lr = 1; tick;
    @(negedge i_Clk); lr = 0; #1 chk(o_SC_Ok && o_SC_Result === 32'h0, "reserved after LR");
    load = 1; alu = 32'h0001_0043; tick;
    @(negedge i_Clk); load = 0; #1 chk(o_SC_Ok, "same word, other byte");
    load = 1; alu = 32'h0001_0044; tick;
    @(negedge i_Clk); load = 0; #1 chk(!o_SC_Ok, "other word");
    load = 1; use_rs1 = 1; rs1 = 32'h0001_0040; alu = 32'h0; tick;
    @(negedge i_Clk); load = 0; use_rs1 = 0; #1 chk(o_SC_Ok, "address from rs1");
    sc = 1; tick;
    @(negedge i_Clk); sc = 0; #1 chk(!o_SC_Ok, "SC ends it");
    /* AMO store data comes from the ALU */
    f3 = 3'b010; acc_w = 1; amo = 1; alu = 32'hCAFE_F00D; rs2 = 32'h1111_1111;
    #1 chk(o_Wdata === 32'hCAFE_F00D && o_BE === 4'hF, "AMO stores the ALU result");
    amo = 0; #1 chk(o_Wdata === 32'h1111_1111, "a store stores rs2");
    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
