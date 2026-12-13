// verilator lint_off UNUSED
// RVP_FETCH
// IF1 and IF2 of the pipeline core, and the PC adder.
//
// IF1  r_PC goes straight out on o_Fetch_Addr, from a flip-flop, so the
//      code SRAM (port 1) takes it at the end of IF1. The PC adder makes
//      the next PC in the same clock.
// IF2  the SRAM data comes out on i_Fetch_Data from the falling edge
//      until just after the next rising edge, half a clock only. The
//      IF2/ID register takes it at the end of IF2.
//
// PC adder  the only adder for the PC, a base mux and an offset mux in
// front of it (codes PBASE and POFF). RVP_HAZARD picks both:
//   sequential          PC in IF1 + 4
//   JAL, predicted      PC in ID  + immediate in ID
//   branch in EX        PC in EX  + immediate in EX, or + 4
//   JALR                rs1 in EX + immediate in EX, bit 0 cleared
// The PC + 4 kept with each instruction (the link value of JAL and JALR)
// is the adder output from the clock the instruction was in IF1. If a
// redirect used the adder in that clock, that instruction is flushed, so
// every instruction that goes on has the right value.
//
// Fetch port  i_Fetch_Ready low means the memory did not take the
// address this clock: IF1 keeps its PC and IF2 gets a bubble. The SoC
// ties it high (port 1 never waits), tests drive it.
//
// Next PC  i_PC_Next_Sel (code PNEXT) picks what a redirect loads: the
// adder (PN_ADDER), or i_Restart_PC for any other code: the PC from MEM
// that RVP_CORE picks, the trap vector (PN_TRAP), mepc (PN_MRET) or the
// PC + 4 of the instruction in MEM after a code store or CSR write
// (PN_RESTART).
//
// Hold and flush
//   i_Stall_ID  ID keeps its instruction (step 2, load-use). The IF2/ID
//               register holds. If IF2 holds an instruction too, IF1
//               holds, and the IF2 data goes into r_Skid, because the
//               SRAM output is gone a clock later.
//   i_Redirect  the PC loads the next PC; IF2 and the IF2/ID
//               register get bubbles. That flushes IF1 and IF2 (and ID's
//               successor), for a redirect from ID or from EX.

module RVP_FETCH #(
    parameter [31:0] P_RESET_VECTOR = 32'h0000_0000
) (
    input             i_Clk,
    input             i_Rst,
    /* fetch port, port 1 of the code SRAM */
    output [31:0]     o_Fetch_Addr,
    output            o_Fetch_En,
    input             i_Fetch_Ready,
    input  [31:0]     i_Fetch_Data,
    /* from RVP_HAZARD */
    input             i_Redirect,
    input  [1:0]      i_PC_Base_Sel,
    input  [1:0]      i_PC_Off_Sel,
    input             i_PC_Clear_0,
    input  [2:0]      i_PC_Next_Sel,
    input  [31:0]     i_Restart_PC,
    input             i_Stall_ID,
    /* adder inputs from later stages */
    input  [31:0]     i_PC_ID,
    input  [31:0]     i_PC_EX,
    input  [31:0]     i_Rs1_EX,
    input  [31:0]     i_Imm_ID,
    input  [31:0]     i_Imm_EX,
    /* IF2/ID register */
    output reg        o_ID_Valid,
    output reg [31:0] o_ID_PC,
    output reg [31:0] o_ID_PC_Plus_4,
    output reg [31:0] o_ID_Instr,
    /* the PC in IF1, for the trace and the debugger */
    output [31:0]     o_PC_IF1
);
    // RV_CODES BEGIN PBASE POFF PNEXT
    /* PC adder base */
    localparam [1:0] PB_IF1 = 2'd0;   // PC in IF1, sequential fetch
    localparam [1:0] PB_ID  = 2'd1;   // PC in ID, JAL or a branch predicted taken
    localparam [1:0] PB_EX  = 2'd2;   // PC in EX, a branch that resolves against its prediction
    localparam [1:0] PB_RS1 = 2'd3;   // rs1 in EX after the forward mux, JALR
    /* PC adder offset */
    localparam [1:0] PO_4      = 2'd0;   // sequential, or the fall through of a mispredicted branch
    localparam [1:0] PO_IMM_ID = 2'd1;   // J or B immediate from RV_DECODE in ID
    localparam [1:0] PO_IMM_EX = 2'd2;   // B or I immediate held in ID/EX
    /* Next PC in RVP_FETCH, after the adder */
    localparam [2:0] PN_ADDER   = 3'd0;   // the PC adder: sequential, branches, JAL, JALR
    localparam [2:0] PN_TRAP    = 3'd1;   // trap vector, from MEM (step 3)
    localparam [2:0] PN_MRET    = 3'd2;   // mepc, from MEM (step 3)
    localparam [2:0] PN_DPC     = 3'd3;   // debug resume (step 5)
    localparam [2:0] PN_RESTART = 3'd4;   // PC + 4 of the MEM instruction, after a store to the code SRAM (step 2) or a CSR write (step 3)
    // RV_CODES END

    reg  [31:0] r_PC;                 // IF1
    reg         r_IF2_Valid;          // IF1/IF2 register
    reg  [31:0] r_IF2_PC, r_IF2_PC4;
    reg         r_Skid_Valid;         // IF2 data kept while ID stalls
    reg  [31:0] r_Skid;

    /* ---------- PC adder ---------- */
    reg [31:0] t_Base, t_Off;
    always @(*) begin
        case (i_PC_Base_Sel)
            PB_IF1:  t_Base = r_PC;
            PB_ID:   t_Base = i_PC_ID;
            PB_EX:   t_Base = i_PC_EX;
            default: t_Base = i_Rs1_EX;
        endcase
        case (i_PC_Off_Sel)
            PO_IMM_ID: t_Off = i_Imm_ID;
            PO_IMM_EX: t_Off = i_Imm_EX;
            default:   t_Off = 32'd4;
        endcase
    end
    wire [31:0] w_Sum  = t_Base + t_Off;
    wire [31:0] w_Next = {w_Sum[31:1], w_Sum[0] & ~i_PC_Clear_0};
    /* PN_TRAP, PN_MRET, PN_RESTART: the PC from MEM, which RVP_CORE picks */
    wire [31:0] w_PC_New = (i_PC_Next_Sel != PN_ADDER) ? i_Restart_PC : w_Next;

    /* IF2 has to keep its instruction: ID is stalled and IF2 is full */
    wire w_IF2_Hold = i_Stall_ID & r_IF2_Valid;
    /* the IF1 instruction moves into IF2 at this edge */
    wire w_IF1_Go   = i_Fetch_Ready & ~w_IF2_Hold;
    wire [31:0] w_IF2_Instr = r_Skid_Valid ? r_Skid : i_Fetch_Data;

    assign o_Fetch_Addr = r_PC;
    assign o_Fetch_En   = 1'b1;
    assign o_PC_IF1     = r_PC;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_PC         <= P_RESET_VECTOR;
            r_IF2_Valid  <= 1'b0;
            r_IF2_PC     <= 32'b0;
            r_IF2_PC4    <= 32'b0;
            r_Skid_Valid <= 1'b0;
            r_Skid       <= 32'b0;
            o_ID_Valid   <= 1'b0;
            o_ID_PC      <= 32'b0;
            o_ID_PC_Plus_4 <= 32'b0;
            o_ID_Instr   <= 32'h0000_0013;   // addi x0, x0, 0
        end
        else begin
            /* IF1 */
            if (i_Redirect)
                r_PC <= w_PC_New;
            else if (w_IF1_Go)
                r_PC <= w_Next;

            /* IF1 to IF2 */
            if (i_Redirect)
                r_IF2_Valid <= 1'b0;
            else if (w_IF1_Go) begin
                r_IF2_Valid <= 1'b1;
                r_IF2_PC    <= r_PC;
                r_IF2_PC4   <= w_Next;
            end
            else if (!w_IF2_Hold)
                r_IF2_Valid <= 1'b0;

            /* IF2 to ID */
            if (i_Redirect)
                o_ID_Valid <= 1'b0;
            else if (!i_Stall_ID) begin
                o_ID_Valid     <= r_IF2_Valid;
                o_ID_PC        <= r_IF2_PC;
                o_ID_PC_Plus_4 <= r_IF2_PC4;
                o_ID_Instr     <= w_IF2_Instr;
            end

            /* skid: the first stalled clock with a full IF2 keeps its data */
            if (i_Redirect || !i_Stall_ID)
                r_Skid_Valid <= 1'b0;
            else if (r_IF2_Valid && !r_Skid_Valid) begin
                r_Skid_Valid <= 1'b1;
                r_Skid       <= i_Fetch_Data;
            end
        end
    end
endmodule
