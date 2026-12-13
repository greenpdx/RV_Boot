// RV_REGFILE testbench, self-checking
// A model array runs beside the block. The block has no reset, so the
// test first shows that unwritten registers read X and x0 reads 0, then
// writes every register. 100000 random clocks follow with every write
// back select (and the free ones, which write 0), writes to x0, reads
// on both ports and the debugger port taking over read port 1 and the
// write port.

module testbench();

reg         i_Clk = 1'b0;
reg  [4:0]  rs1 = 0, rs2 = 0, rd = 0, dbg_reg = 0;
reg         we = 0, dbg_on = 0, dbg_wr = 0;
reg  [3:0]  wb_sel = 0;
reg  [31:0] v_alu = 0, v_mem = 0, v_pc4 = 0, v_csr = 0, v_mul = 0, v_crc = 0, v_sc = 0, dbg_wd = 0;
wire [31:0] o_Rs1_Data, o_Rs2_Data;
reg  [31:0] model [0:31];
reg  [31:0] wbv;
integer     errors = 0, total = 0, n, k;

always #5 i_Clk = ~i_Clk;

RV_REGFILE dut (
    .i_Clk(i_Clk), .i_Rs1(rs1), .i_Rs2(rs2), .i_Rd(rd), .i_Write_Enable(we), .i_WB_Sel(wb_sel),
    .i_ALU_Result(v_alu), .i_Load_Data(v_mem), .i_PC_Plus_4(v_pc4), .i_CSR_Rdata(v_csr),
    .i_MUL_Result(v_mul), .i_CRC_Result(v_crc), .i_SC_Result(v_sc),
    .i_Dbg_On(dbg_on), .i_Dbg_Reg(dbg_reg), .i_Dbg_Write(dbg_wr), .i_Dbg_Wdata(dbg_wd),
    .o_Rs1_Data(o_Rs1_Data), .o_Rs2_Data(o_Rs2_Data)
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

always @(*) begin
    case (wb_sel)
        4'd0: wbv = v_alu;  4'd1: wbv = v_mem;  4'd2: wbv = v_pc4;  4'd3: wbv = v_csr;
        4'd4: wbv = v_mul;  4'd5: wbv = v_crc;  4'd6: wbv = v_sc;   default: wbv = 32'h0;
    endcase
end

initial begin
    model[0] = 32'h0;
    /* no reset, x0 is 0 and the others are unknown */
    rs1 = 0; rs2 = 0; #1 chk(o_Rs1_Data === 32'h0 && o_Rs2_Data === 32'h0, "x0 reads 0");
    rs1 = 7; rs2 = 31; #1 chk(o_Rs1_Data === 32'hx && o_Rs2_Data === 32'hx, "unwritten registers are unknown");
    /* write every register once through the ALU input */
    for (k = 0; k < 32; k = k + 1) begin
        @(negedge i_Clk); we = 1; rd = k; wb_sel = 0; v_alu = 32'hA500_0000 + k;
        if (k != 0) model[k] = v_alu;
    end
    @(negedge i_Clk); we = 0;
    for (k = 0; k < 32; k = k + 1) begin
        rs1 = k; rs2 = 31 - k; #1;
        chk(o_Rs1_Data === model[k] && o_Rs2_Data === model[31 - k], "first write and read");
    end
    /* random */
    for (n = 0; n < 100000; n = n + 1) begin
        @(negedge i_Clk);
        rs1 = $random; rs2 = $random; rd = $random; we = $random; wb_sel = $random;
        if (n[0]) wb_sel = {$random} % 7;
        v_alu = $random; v_mem = $random; v_pc4 = $random; v_csr = $random; v_mul = $random; v_crc = $random;
        v_sc = $random & 1; dbg_on = (($random & 7) == 0); dbg_reg = $random; dbg_wr = $random; dbg_wd = $random;
        #1;
        chk(o_Rs1_Data === model[dbg_on ? dbg_reg : rs1], "read port 1");
        chk(o_Rs2_Data === model[rs2], "read port 2");
        @(posedge i_Clk);
        if (dbg_on) begin
            if (dbg_wr && dbg_reg != 0) model[dbg_reg] = dbg_wd;
        end
        else if (we && rd != 0) model[rd] = wbv;
        #1;
        chk(o_Rs1_Data === model[dbg_on ? dbg_reg : rs1] && o_Rs2_Data === model[rs2], "after the clock");
    end
    for (k = 0; k < 32; k = k + 1) begin
        dbg_on = 0; rs1 = k; #1 chk(o_Rs1_Data === model[k], "final sweep");
    end
    if (errors == 0) $display("PASSED, %0d of %0d", total, total);
    else             $display("FAILED, %0d of %0d wrong", errors, total);
    $finish;
end

endmodule
