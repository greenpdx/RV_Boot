// verilator lint_off UNUSEDPARAM
// RVP_HAZARD
// Pipeline control of the pipeline core, all combinational: the forward
// selects, the stalls, the redirect (what the next PC is), and the
// flushes. There is no state machine: every clock each stage either takes
// the instruction before it, keeps its own (stall) or takes a bubble
// (flush), from the rules below.
//
// Freeze (o_Hold)  a load or store in MEM and the data port not ready: the
// first clock of an SRAM read, or the bus is with the DMA; or a WFI in MEM
// waiting for an interrupt (i_MEM_Wait). IF1 to MEM keep what they have,
// WB gets a bubble. Nothing redirects while frozen.
//
// Load-use stall  the load or CSR instruction in EX (i_EX_Load) writes a
// register the ID instruction reads. IF1, IF2 and ID keep theirs, EX gets
// a bubble. The value is in MEM/WB (the MDR, the old CSR value) by the
// time that instruction reaches EX: FW_WB.
// EX busy (step 4)  a MUL or crc in EX waits for its unit (i_EX_Busy).
// IF1, IF2 and ID keep theirs (o_Stall_ID), ID/EX keeps the instruction
// (o_Hold_EX) and RVP_EXEC gives EX/MEM a bubble; MEM and WB go on. A
// restart from MEM still flushes EX (RVP_DECODE kills under o_Hold_EX).
// o_Stall_ID is high for all three, which is what RVP_FETCH needs.
//
// Next PC, highest priority first
//   MEM debug: entering debug mode, or halted     PN_DPC, dpc (step 5): every
//                halted clock redirects, so the pipeline stays empty
//   MEM trap (exception or interrupt)             PN_TRAP, the trap vector
//   MEM MRET                                      PN_MRET, mepc
//   MEM restart: a store to the code SRAM ended,  PN_RESTART, its PC + 4
//                or a CSR write
//   EX  JALR             base rs1 (forwarded) + immediate in EX, bit 0 cleared
//   EX  branch, taken but not predicted      base PC in EX + immediate in EX
//   EX  branch, predicted taken, not taken   base PC in EX + 4
//   ID  JAL, or a branch predicted taken      base PC in ID + immediate in ID
//   no redirect                              base PC in IF1 + 4
// RVP_CORE gives the PC for the three MEM cases (i_Restart_PC on
// RVP_FETCH). All three flush IF1, IF2, ID and EX (o_Kill_EX, o_Kill_MEM);
// a trap also kills the MEM instruction itself (RVP_MEM i_Trap). A
// redirect from EX flushes IF1, IF2 and ID (o_Kill_EX). A redirect from ID
// flushes IF1 and IF2; the JAL or branch in ID goes on. RVP_FETCH does
// the IF1 and IF2 part for all three.
//
// Forwarding, for rs1 and rs2 of the instruction in EX
//   FW_MEM  the instruction in MEM writes that register (never a load
//           still in MEM: the load-use stall keeps its user back)
//   FW_WB   else the instruction in WB writes it (a load: the MDR)
//   FW_REG  else the value read in ID
// x0 never forwards (RVP_DECODE also gives 0 for a register not read).

module RVP_HAZARD (
    /* ID */
    input            i_Jump_ID,
    input  [4:0]     i_ID_Rs1,
    input  [4:0]     i_ID_Rs2,
    /* EX */
    input  [4:0]     i_EX_Rs1,
    input  [4:0]     i_EX_Rs2,
    input            i_EX_Load,
    input  [4:0]     i_EX_Rd,
    input            i_EX_Jalr,
    input            i_EX_Mispredict,
    input            i_EX_Taken,
    input            i_EX_Busy,
    /* MEM and WB */
    input            i_MEM_We,
    input  [4:0]     i_MEM_Rd,
    input            i_MEM_Busy,
    input            i_MEM_Wait,
    input            i_MEM_Debug,
    input            i_MEM_Trap,
    input            i_MEM_Mret,
    input            i_MEM_Restart,
    input            i_WB_We,
    input  [4:0]     i_WB_Rd,
    /* control */
    output [1:0]     o_Fwd_Rs1,
    output [1:0]     o_Fwd_Rs2,
    output           o_Redirect,
    output reg [1:0] o_PC_Base_Sel,
    output reg [1:0] o_PC_Off_Sel,
    output [2:0]     o_PC_Next_Sel,
    output           o_PC_Clear_0,
    output           o_Kill_EX,
    output           o_Kill_MEM,
    output           o_Stall_ID,
    output           o_Hold,
    output           o_Hold_EX
);
    // RV_CODES BEGIN PBASE POFF PNEXT FWD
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
    /* Forward select for rs1 and rs2 in EX */
    localparam [1:0] FW_REG = 2'd0;   // the value read in ID (with write-through from WB)
    localparam [1:0] FW_MEM = 2'd1;   // rd value in EX/MEM
    localparam [1:0] FW_WB  = 2'd2;   // rd value in MEM/WB
    // RV_CODES END

    assign o_Hold = i_MEM_Busy | i_MEM_Wait;
    wire w_Load_Use = i_EX_Load && i_EX_Rd != 5'd0 &&
                      (i_EX_Rd == i_ID_Rs1 || i_EX_Rd == i_ID_Rs2);
    assign o_Hold_EX  = o_Hold | i_EX_Busy;
    assign o_Stall_ID = o_Hold_EX | w_Load_Use;

    wire w_Restart     = i_MEM_Debug | i_MEM_Trap | i_MEM_Mret | i_MEM_Restart;   /* from MEM */
    wire w_EX_Redirect = !o_Hold && (i_EX_Jalr | i_EX_Mispredict);
    wire w_ID_Redirect = i_Jump_ID & ~o_Stall_ID;

    assign o_Redirect    = w_Restart | w_EX_Redirect | w_ID_Redirect;
    assign o_Kill_EX     = w_Restart | w_EX_Redirect;
    assign o_Kill_MEM    = w_Restart;
    assign o_PC_Next_Sel = i_MEM_Debug ? PN_DPC : i_MEM_Trap ? PN_TRAP : i_MEM_Mret ? PN_MRET :
                           i_MEM_Restart ? PN_RESTART : PN_ADDER;
    assign o_PC_Clear_0  = !w_Restart && w_EX_Redirect && i_EX_Jalr;

    always @(*) begin
        if (w_EX_Redirect && i_EX_Jalr) begin
            o_PC_Base_Sel = PB_RS1;
            o_PC_Off_Sel  = PO_IMM_EX;
        end
        else if (w_EX_Redirect) begin
            o_PC_Base_Sel = PB_EX;
            o_PC_Off_Sel  = i_EX_Taken ? PO_IMM_EX : PO_4;
        end
        else if (w_ID_Redirect) begin
            o_PC_Base_Sel = PB_ID;
            o_PC_Off_Sel  = PO_IMM_ID;
        end
        else begin
            o_PC_Base_Sel = PB_IF1;
            o_PC_Off_Sel  = PO_4;
        end
    end

    /* every input is an argument: a function that reads module signals
       is only re-evaluated when its arguments change */
    function [1:0] fwd(input [4:0] rs, input mem_we, input [4:0] mem_rd,
                       input wb_we, input [4:0] wb_rd);
        if (rs != 5'd0 && mem_we && mem_rd == rs)
            fwd = FW_MEM;
        else if (rs != 5'd0 && wb_we && wb_rd == rs)
            fwd = FW_WB;
        else
            fwd = FW_REG;
    endfunction
    assign o_Fwd_Rs1 = fwd(i_EX_Rs1, i_MEM_We, i_MEM_Rd, i_WB_We, i_WB_Rd);
    assign o_Fwd_Rs2 = fwd(i_EX_Rs2, i_MEM_We, i_MEM_Rd, i_WB_We, i_WB_Rd);
endmodule
