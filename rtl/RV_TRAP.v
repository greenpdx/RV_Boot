// RV_TRAP
// Trap decision for RVP_CORE, Machine mode only. Combinational: says if
// the instruction in MEM traps, and gives cause, mtval and the trap vector.
//
// RVP_CORE asks for the checks of the instruction at its commit point
//   i_Chk_IRQ      first clock of a valid instruction in MEM
//   i_Chk_Decode   a valid instruction in MEM
//   i_Chk_Jump     a jump or taken branch whose target has bit 1 set
//   i_Access_R     a load, i_Access_W a store or AMO
//   i_Fetch_Fault  the instruction was fetched from outside the code SRAM
//
// Priority
//   interrupt, fetch access fault, illegal, ECALL, EBREAK, misaligned
//   jump target, misaligned load, load access fault, misaligned store,
//   store access fault
//
// Access fault  i_Bus_Error from RV_BUS: an address nothing answers. It
//   only counts with an access strobe.
//
// Interrupts  MEI (11), then MSI (3), then MTI (7), then the lowest set
//   bit of i_IRQ_Ready, which RV_CSR_FILE has already masked by mie, mip
//   and mstatus.MIE. o_IRQ_Wake is any mie and mip bit, for WFI.
//
// Jump  i_Jump_Target is the target, for mtval; i_Target_1 is its bit 1
//   (no C extension, JALR clears bit 0).
//
// mtval  illegal gives the instruction, EBREAK the PC, a misaligned jump
//   the target, fetch, load and store faults the address, ECALL and
//   interrupts 0.
//
// Vector  mtvec mode 01 and an interrupt gives base + 4 x code, all else
//   gives base.

module RV_TRAP #(
    parameter [4:0] P_CAUSE_MISALIGN_FETCH = 5'd0,
    parameter [4:0] P_CAUSE_FAULT_FETCH    = 5'd1,
    parameter [4:0] P_CAUSE_ILLEGAL        = 5'd2,
    parameter [4:0] P_CAUSE_BREAKPOINT     = 5'd3,
    parameter [4:0] P_CAUSE_MISALIGN_LOAD  = 5'd4,
    parameter [4:0] P_CAUSE_FAULT_LOAD     = 5'd5,
    parameter [4:0] P_CAUSE_MISALIGN_STORE = 5'd6,
    parameter [4:0] P_CAUSE_FAULT_STORE    = 5'd7,
    parameter [4:0] P_CAUSE_ECALL_M        = 5'd11,
    parameter [4:0] P_IRQ_MEI              = 5'd11,
    parameter [4:0] P_IRQ_MSI              = 5'd3,
    parameter [4:0] P_IRQ_MTI              = 5'd7
) (
    input         i_Chk_IRQ,
    input         i_Chk_Decode,
    input         i_Chk_Jump,
    input         i_Access_R,
    input         i_Access_W,
    input         i_Fetch_Fault,
    input         i_Illegal,
    input         i_CSR_Illegal,
    input         i_Ecall,
    input         i_Ebreak,
    input  [31:0] i_Jump_Target,
    input         i_Target_1,
    input         i_Misaligned_Load,
    input         i_Misaligned_Store,
    input         i_Bus_Error,
    input  [31:0] i_Mem_Addr,
    input  [31:0] i_PC,
    input  [31:0] i_Instruction,
    input  [31:0] i_IRQ_Ready,
    input  [31:0] i_Mie,
    input  [31:0] i_Mip,
    input  [31:0] i_Mtvec,
    output        o_Trap,
    output [31:0] o_Trap_Cause,
    output [31:0] o_Trap_Value,
    output [31:0] o_Mtvec_Target,
    output        o_IRQ_Wake
);
    /* ---------- interrupt pick ---------- */
    reg [4:0] r_IRQ_Code;
    integer k;
    always @(*) begin
        r_IRQ_Code = 5'd0;
        for (k = 31; k >= 0; k = k - 1)
            if (i_IRQ_Ready[k]) r_IRQ_Code = k[4:0];
        if (i_IRQ_Ready[P_IRQ_MTI]) r_IRQ_Code = P_IRQ_MTI;
        if (i_IRQ_Ready[P_IRQ_MSI]) r_IRQ_Code = P_IRQ_MSI;
        if (i_IRQ_Ready[P_IRQ_MEI]) r_IRQ_Code = P_IRQ_MEI;
    end

    wire w_IRQ      = i_Chk_IRQ & (i_IRQ_Ready != 32'b0);
    wire w_Illegal  = i_Illegal | i_CSR_Illegal;
    wire w_Jump_Bad = i_Chk_Jump & i_Target_1;

    /* ---------- pick the trap ---------- */
    reg        r_Trap, r_Is_IRQ;
    reg [31:0] r_Cause, r_Value;
    always @(*) begin
        r_Trap   = 1'b1;
        r_Is_IRQ = 1'b0;
        r_Cause  = 32'b0;
        r_Value  = 32'b0;
        if (w_IRQ) begin
            r_Is_IRQ = 1'b1;
            r_Cause  = {1'b1, 26'b0, r_IRQ_Code};
        end
        else if (i_Fetch_Fault) begin
            r_Cause  = {27'b0, P_CAUSE_FAULT_FETCH};
            r_Value  = i_PC;
        end
        else if (i_Chk_Decode & w_Illegal) begin
            r_Cause  = {27'b0, P_CAUSE_ILLEGAL};
            r_Value  = i_Instruction;
        end
        else if (i_Chk_Decode & i_Ecall)
            r_Cause  = {27'b0, P_CAUSE_ECALL_M};
        else if (i_Chk_Decode & i_Ebreak) begin
            r_Cause  = {27'b0, P_CAUSE_BREAKPOINT};
            r_Value  = i_PC;
        end
        else if (w_Jump_Bad) begin
            r_Cause  = {27'b0, P_CAUSE_MISALIGN_FETCH};
            r_Value  = i_Jump_Target;
        end
        else if (i_Access_R & i_Misaligned_Load) begin
            r_Cause  = {27'b0, P_CAUSE_MISALIGN_LOAD};
            r_Value  = i_Mem_Addr;
        end
        else if (i_Access_R & i_Bus_Error) begin
            r_Cause  = {27'b0, P_CAUSE_FAULT_LOAD};
            r_Value  = i_Mem_Addr;
        end
        else if (i_Access_W & i_Misaligned_Store) begin
            r_Cause  = {27'b0, P_CAUSE_MISALIGN_STORE};
            r_Value  = i_Mem_Addr;
        end
        else if (i_Access_W & i_Bus_Error) begin
            r_Cause  = {27'b0, P_CAUSE_FAULT_STORE};
            r_Value  = i_Mem_Addr;
        end
        else
            r_Trap   = 1'b0;
    end

    assign o_Trap       = r_Trap;
    assign o_Trap_Cause = r_Cause;
    assign o_Trap_Value = r_Value;

    /* ---------- vector ---------- */
    wire [31:0] w_Base     = {i_Mtvec[31:2], 2'b00};
    wire        w_Vectored = (i_Mtvec[1:0] == 2'b01) & r_Is_IRQ;
    assign o_Mtvec_Target  = w_Vectored ? (w_Base + {25'b0, r_IRQ_Code, 2'b00}) : w_Base;

    assign o_IRQ_Wake = ((i_Mie & i_Mip) != 32'b0);

endmodule
