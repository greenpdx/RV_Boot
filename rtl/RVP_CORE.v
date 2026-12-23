// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RVP_CORE
// The pipeline core, 6 stages in order: IF1 IF2 ID EX MEM WB.
//
//   RVP_FETCH    IF1 and IF2: PC, the PC adder, fetch port, IF2/ID
//   RVP_DECODE   ID: RV_DECODE, register read, redirect from ID, ID/EX
//   RVP_EXEC     EX: forward muxes, RV_EXEC, branch check, JALR, EX/MEM
//   RVP_MEM      MEM: the data port through RV_MEM, MEM/WB
//   RV_REGFILE   x1 to x31, read in ID, written in WB
//   RVP_HAZARD   forward selects, stalls, redirect and flush
//
// Ports  the same as RV_CORE, so step 6 can swap it into RV_SOC, plus the
// fetch port to port 1 of the code SRAM:
//   o_Fetch_Addr, o_Fetch_En   the PC in IF1, from a flip-flop
//   i_Fetch_Ready              high when the memory takes the address
//                              this clock; the SoC ties it high
//   i_Fetch_Data               the word, in the next clock (IF2)
//
// Steps 1 to 5 (this file)  ALU, B, LUI, AUIPC, branches, JAL, JALR,
// FENCE, loads and stores, CSRs, traps, interrupts, MRET, WFI, MUL, crc,
// LR, SC, the AMOs and debug mode: everything RV_CORE runs.
// P_PREDICT 1 predicts backward branches taken in ID.
//
// Commit point (step 3)  MEM. RV_CSR_FILE and RV_TRAP, as in RV_CORE, act
// on the instruction in MEM, the oldest one not done, so traps are
// precise: older instructions are in WB and finish, younger ones are
// flushed. What earlier stages find rides down with the instruction
// (illegal, ECALL, EBREAK from ID; a misaligned jump target from EX).
//   Fetch fault  checked in MEM on the PC of the instruction: outside
//                the code SRAM.
//   Interrupt    taken on a valid instruction in its first clock in MEM
//                (r_MEM_First), before it touches the bus: it does not
//                run and mepc is its PC. RV_CORE checks in FETCH, before
//                the instruction, so both take it on the same one.
//   Code snoop   i_Code_Snoop: another bus master (the DMA, or the
//                debugger's system bus) wrote the code SRAM. Up to 4
//                instructions may already be fetched from there, so the
//                next instruction to reach MEM is stopped in its first
//                clock, like an interrupt but with no trap, and fetch
//                starts again at its PC (PN_RESTART). Every instruction
//                that runs after the write is then fetched after it, as
//                on RV_CORE, which fetches each instruction just before
//                it runs. A halt wins; the snoop wins over traps and
//                interrupts, which are taken on the refetched copy.
//   Trap         RV_CSR_FILE takes it at the end of the clock, MEM/WB
//                gets a bubble, IF1 to EX are flushed, fetch goes to the
//                vector (PN_TRAP). The data strobes stay low (or for a
//                bus error, o_Mem_Write stays low).
//   CSR          read and written in MEM; the old value goes to MEM/WB.
//                A write (CSRRW, or RS, RC with a source not 0) restarts
//                fetch at PC + 4 (PN_RESTART), so mstatus and mtvec changes
//                hold for every younger instruction.
//   MRET         in MEM: RV_CSR_FILE i_Mret, flush, fetch from mepc.
//   WFI          waits in MEM (o_Hold) until RV_TRAP o_IRQ_Wake.
//
// MUL and crc (step 4)  RV_IMUL and RV_XICRC in EX (RVP_EXEC), which holds
// the instruction until the unit is done; nothing behind it moves.
// LR, SC, AMO (step 4)  in MEM (RVP_MEM): the LR/SC reservation of RV_MEM,
// ended by a trap or MRET (i_Res_Clear), and the AMO read then write,
// both checked as a store, with o_Bus_Lock high from the read to the
// write.
//
// Debug (step 5)  RVDB_CSR, as in RV_CORE (dcsr, dpc, two execute
// triggers), and the same debug port. Halting is decided in MEM, like an
// interrupt and before it: in the first clock of a valid instruction in
// MEM, RVDB_CSR o_Halt_Now (a trigger on its PC, a halt request, or a step
// done) halts before it runs, so dpc is its PC; an EBREAK with ebreakm
// halts instead of trapping, dpc its PC. Entering debug kills the
// MEM instruction as a trap does (no strobe, no commit, MEM/WB bubble),
// flushes IF1 to EX, clears the reservation, and sets r_Halted. While
// halted the pipeline is empty: every clock redirects fetch to dpc
// (PN_DPC), so nothing gets past IF1, and the register file and CSR file
// ports belong to the debugger, as in RV_CORE. Fetch starts at dpc the clock
// after resume. A step is done
// when an instruction commits or a trap is taken (RVDB_CSR i_PC_Write);
// the next instruction then halts as it reaches MEM. While stepping with
// stepie 0 interrupts are masked, and o_Dbg_Wake ends a WFI.
// o_Dbg_State gives the RV_CORE state codes where they mean the same: 8
// halted, 7 waiting in WFI, 11 a trap this clock, else 1 with a valid
// instruction in MEM and 0 without. o_Dbg_PC is dpc while halted, else
// the MEM PC.
//
// Data port  the same signals and handshake as RV_CORE: an access holds
// its address, from a flip-flop, until i_Mem_Ready. o_Access_X is always
// 0: fetches go through the fetch port.
//
// w_Tr_Commit (simulation)  an instruction leaves MEM without a trap: the
// point where interrupts are decided, for the testbench schedule.
//
// Retire trace  an instruction retires in WB, the clock its rd is written.
// The w_Tr_* wires at the end mean the same as in RV_CORE, for
// tb/RV_TRACE.v.

module RVP_CORE #(
    parameter [31:0] P_RESET_VECTOR = 32'h0000_0000,
    parameter        P_PREDICT      = 1,
    parameter [31:0] P_CODE_BYTES   = 32'h0000_2000
) (
    input         i_Clk,
    /* i_Rst is synchronous; it also blocks register file writes, through
       the clock gate enables (latches), so lint sees an async use */
    /* verilator lint_off SYNCASYNCNET */
    input         i_Rst,
    /* verilator lint_on SYNCASYNCNET */
    /* fetch port */
    output [31:0] o_Fetch_Addr,
    output        o_Fetch_En,
    input         i_Fetch_Ready,
    input  [31:0] i_Fetch_Data,
    input         i_Code_Snoop,      /* a write into the code SRAM by another bus master */
    /* data port, as RV_CORE (step 2) */
    input  [31:0] i_Mem_Read_Data,
    input         i_Mem_Ready,
    input         i_Bus_Error,
    input  [31:0] i_IRQ_Hw,
    output [31:0] o_Mem_Addr,
    output [31:0] o_Mem_Write_Data,
    output [3:0]  o_Byte_Enable,
    output        o_Mem_Write,
    output        o_Mem_Read,
    output        o_Access_W,
    output        o_Access_X,
    output        o_Load_Done,
    output        o_Bus_Lock,
    output        o_Atomic,
    /* debugger, as RV_CORE (step 5) */
    input         i_Dbg_Halt_Req,
    input         i_Dbg_Resume_Req,
    input  [15:0] i_Dbg_Regno,
    input         i_Dbg_Access,
    input         i_Dbg_Write,
    input  [31:0] i_Dbg_Wdata,
    output [31:0] o_Dbg_Rdata,
    output        o_Dbg_Err,
    output        o_Halted,
    output [31:0] o_Dbg_PC,
    output [3:0]  o_Dbg_State
);
    // RV_CODES BEGIN UNIT SUB PNEXT
    /* Unit, which block runs the instruction */
    localparam [3:0] U_ALU    = 4'd0;   // one ALU cycle, write rd
    localparam [3:0] U_LSU    = 4'd1;   // memory access, the sub op says which
    localparam [3:0] U_BRANCH = 4'd2;   // branch compare, target in the ALU (FSM core) or the PC adder (RVP_CORE)
    localparam [3:0] U_JUMP   = 4'd3;   // JAL and JALR
    localparam [3:0] U_MUL    = 4'd4;   // RV_IMUL, op is funct3
    localparam [3:0] U_CRC    = 4'd5;   // RV_XICRC, op is funct3
    localparam [3:0] U_CSR    = 4'd6;   // RV_CSR_FILE, op is funct3
    localparam [3:0] U_SYS    = 4'd7;   // ECALL EBREAK MRET WFI FENCE
    /* Sub op, which instruction inside the unit */
    localparam [2:0] S_NONE   = 3'd0;   // ALU, BRANCH, MUL, CRC, CSR use funct3
    localparam [2:0] S_LOAD   = 3'd0;   // LSU
    localparam [2:0] S_STORE  = 3'd1;   // LSU
    localparam [2:0] S_LR     = 3'd2;   // LSU, load and set the reservation
    localparam [2:0] S_SC     = 3'd3;   // LSU, store if reserved, rd = 0 or 1
    localparam [2:0] S_AMO    = 3'd4;   // LSU, load, ALU op, store
    localparam [2:0] S_JAL    = 3'd0;   // JUMP
    localparam [2:0] S_JALR   = 3'd1;   // JUMP, clear bit 0 of the target
    localparam [2:0] S_ECALL  = 3'd0;   // SYS
    localparam [2:0] S_EBREAK = 3'd1;   // SYS
    localparam [2:0] S_MRET   = 3'd2;   // SYS
    localparam [2:0] S_WFI    = 3'd3;   // SYS
    localparam [2:0] S_FENCE  = 3'd4;   // SYS, a NOP
    /* Next PC in RVP_FETCH, after the adder */
    localparam [2:0] PN_ADDER   = 3'd0;   // the PC adder: sequential, branches, JAL, JALR
    localparam [2:0] PN_TRAP    = 3'd1;   // trap vector, from MEM (step 3)
    localparam [2:0] PN_MRET    = 3'd2;   // mepc, from MEM (step 3)
    localparam [2:0] PN_DPC     = 3'd3;   // debug resume (step 5)
    localparam [2:0] PN_RESTART = 3'd4;   // PC + 4 of the MEM instruction, after a store to the code SRAM (step 2) or a CSR write (step 3)
    // RV_CODES END
    // RV_CODES BEGIN WB
    /* Value written to rd */
    localparam [3:0] WB_ALU  = 4'd0;
    localparam [3:0] WB_MEM  = 4'd1;   // load, LR, AMO old value
    localparam [3:0] WB_PC4  = 4'd2;   // JAL and JALR
    localparam [3:0] WB_CSR  = 4'd3;
    localparam [3:0] WB_MUL  = 4'd4;
    localparam [3:0] WB_CRC  = 4'd5;
    localparam [3:0] WB_ATOM = 4'd6;   // SC result, 0 stored, 1 failed
    // RV_CODES END

    /* ---------- IF1, IF2 ---------- */
    wire        w_Redirect, w_PC_Clear_0, w_Stall_ID, w_Kill_EX, w_Kill_MEM, w_Hold;
    wire [2:0]  w_PC_Next_Sel;
    wire [31:0] w_Restart_PC;
    wire [1:0]  w_PC_Base_Sel, w_PC_Off_Sel;
    wire        w_ID_Valid;
    wire [31:0] w_ID_PC, w_ID_PC4, w_ID_Instr, w_PC_IF1;
    wire [31:0] w_Imm_ID, w_Rs1_Fwd, w_Rs2_Fwd;
    wire [4:0]  w_ID_Rs1_Read, w_ID_Rs2_Read;

    /* ID/EX */
    wire        w_EX_Valid, w_EX_We, w_EX_B_Sel, w_EX_Illegal, w_EX_Pred;
    wire [31:0] w_EX_PC, w_EX_PC4, w_EX_Instr, w_EX_Rs1_Data, w_EX_Rs2_Data, w_EX_Imm;
    wire [4:0]  w_EX_Rd, w_EX_Rs1, w_EX_Rs2;
    wire [5:0]  w_EX_ALU_Op;
    wire [1:0]  w_EX_A_Sel;
    wire [2:0]  w_EX_Funct3, w_EX_Sub_Op;
    wire [3:0]  w_EX_Unit;

    /* EX/MEM, MEM/WB */
    wire        w_MEM_Valid, w_MEM_We, w_WB_Valid, w_WB_We;
    wire [31:0] w_MEM_PC, w_MEM_Instr, w_MEM_Result, w_WB_PC, w_WB_Instr, w_WB_Result;
    wire [4:0]  w_MEM_Rd, w_WB_Rd;
    wire [31:0] w_MEM_PC4, w_MEM_Store_Data, w_EX_Addr;
    wire [2:0]  w_MEM_Funct3;
    wire        w_MEM_Load, w_MEM_Store, w_Mem_Go, w_EX_Load, w_Mem_Busy, w_Restart;
    wire        w_WB_Store;
    wire [3:0]  w_MEM_Unit;
    wire [2:0]  w_MEM_Sub_Op;
    wire        w_MEM_Illegal, w_MEM_Jump_Bad, w_Code_Store, w_Mis_Load, w_Mis_Store;
    wire        w_Trap, w_No_Access, w_Mret_Go, w_CSR_Write, w_Wfi_Wait, w_MEM_CSR;
    wire [31:0] w_CSR_Rdata;
    wire [31:0] w_WB_Mem_Addr, w_WB_Mem_Data;
    wire [3:0]  w_WB_Mem_BE;
    wire        w_EX_Busy, w_Hold_EX, w_MEM_Amo;
    wire        w_Stop, w_Enter_Debug, w_Snoop_Go;
    reg         r_Snoop;                /* code SRAM written by another master, fetch not yet restarted */
    wire [5:0]  w_MEM_ALU_Op;

    wire        w_Jump_ID, w_EX_Jalr, w_EX_Mispredict, w_EX_Taken;
    wire [1:0]  w_Fwd_Rs1, w_Fwd_Rs2;
    wire [4:0]  w_Rs1, w_Rs2;
    wire [31:0] w_Rs1_Data, w_Rs2_Data, w_RF_Write_Data;

    RVP_FETCH #(.P_RESET_VECTOR(P_RESET_VECTOR)) u_fetch (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .o_Fetch_Addr(o_Fetch_Addr), .o_Fetch_En(o_Fetch_En),
        .i_Fetch_Ready(i_Fetch_Ready), .i_Fetch_Data(i_Fetch_Data),
        .i_Redirect(w_Redirect), .i_PC_Base_Sel(w_PC_Base_Sel), .i_PC_Off_Sel(w_PC_Off_Sel),
        .i_PC_Clear_0(w_PC_Clear_0), .i_PC_Next_Sel(w_PC_Next_Sel), .i_Restart_PC(w_Restart_PC),
        .i_Stall_ID(w_Stall_ID),
        .i_PC_ID(w_ID_PC), .i_PC_EX(w_EX_PC), .i_Rs1_EX(w_Rs1_Fwd),
        .i_Imm_ID(w_Imm_ID), .i_Imm_EX(w_EX_Imm),
        .o_ID_Valid(w_ID_Valid), .o_ID_PC(w_ID_PC), .o_ID_PC_Plus_4(w_ID_PC4),
        .o_ID_Instr(w_ID_Instr), .o_PC_IF1(w_PC_IF1)
    );

    /* ---------- ID ---------- */
    RVP_DECODE #(.P_PREDICT(P_PREDICT)) u_decode (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_Valid(w_ID_Valid), .i_PC(w_ID_PC), .i_PC_Plus_4(w_ID_PC4), .i_Instr(w_ID_Instr),
        .i_Stall_ID(w_Stall_ID), .i_Kill_EX(w_Kill_EX),
        .i_Hold_EX(w_Hold_EX), .i_EX_Rs1_Fwd(w_Rs1_Fwd), .i_EX_Rs2_Fwd(w_Rs2_Fwd),
        .o_Rs1(w_Rs1), .o_Rs2(w_Rs2), .o_Rs1_Read(w_ID_Rs1_Read), .o_Rs2_Read(w_ID_Rs2_Read), .i_Rs1_Data(w_Rs1_Data), .i_Rs2_Data(w_Rs2_Data),
        .i_WB_We(w_WB_We), .i_WB_Rd(w_WB_Rd), .i_WB_Data(w_RF_Write_Data),
        .o_Jump_ID(w_Jump_ID), .o_Imm(w_Imm_ID),
        .o_EX_Valid(w_EX_Valid), .o_EX_PC(w_EX_PC), .o_EX_PC_Plus_4(w_EX_PC4),
        .o_EX_Instr(w_EX_Instr), .o_EX_Rd(w_EX_Rd), .o_EX_We(w_EX_We),
        .o_EX_Rs1(w_EX_Rs1), .o_EX_Rs2(w_EX_Rs2),
        .o_EX_Rs1_Data(w_EX_Rs1_Data), .o_EX_Rs2_Data(w_EX_Rs2_Data), .o_EX_Imm(w_EX_Imm),
        .o_EX_ALU_Op(w_EX_ALU_Op), .o_EX_A_Sel(w_EX_A_Sel), .o_EX_B_Sel(w_EX_B_Sel),
        .o_EX_Funct3(w_EX_Funct3), .o_EX_Unit(w_EX_Unit), .o_EX_Sub_Op(w_EX_Sub_Op),
        .o_EX_Illegal(w_EX_Illegal), .o_EX_Pred(w_EX_Pred)
    );

    /* the debugger's register number decode, used by the register file
       below; the rest of the debug logic is further down */
    wire        w_Dbg_GPR = (i_Dbg_Regno[15:5] == 11'h080);
    wire        w_Dbg_CSR = (i_Dbg_Regno[15:12] == 4'h0);
    wire        w_Dbg_Wr  = o_Halted & i_Dbg_Access & i_Dbg_Write;

    /* register file: read in ID, written in WB. Only the ALU input of its
       write back select is used, every value comes through MEM/WB. */
    RV_REGFILE u_rf (
        .i_Clk(i_Clk),
        .i_Rs1(w_Rs1), .i_Rs2(w_Rs2), .i_Rd(w_WB_Rd), .i_Write_Enable(w_WB_We & ~i_Rst),   /* a reset writes no register */
        .i_WB_Sel(WB_ALU), .i_ALU_Result(w_WB_Result), .i_Load_Data(32'b0),
        .i_PC_Plus_4(32'b0), .i_CSR_Rdata(32'b0), .i_MUL_Result(32'b0),
        .i_CRC_Result(32'b0), .i_SC_Result(32'b0),
        .i_Dbg_On(o_Halted), .i_Dbg_Reg(i_Dbg_Regno[4:0]),
        .i_Dbg_Write(w_Dbg_Wr & w_Dbg_GPR), .i_Dbg_Wdata(i_Dbg_Wdata),
        .o_Rs1_Data(w_Rs1_Data), .o_Rs2_Data(w_Rs2_Data), .o_Write_Data(w_RF_Write_Data)
    );

    /* ---------- EX ---------- */
    RVP_EXEC u_exec (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_Valid(w_EX_Valid), .i_PC(w_EX_PC), .i_PC_Plus_4(w_EX_PC4), .i_Instr(w_EX_Instr),
        .i_Rd(w_EX_Rd), .i_We(w_EX_We), .i_Rs1_Data(w_EX_Rs1_Data), .i_Rs2_Data(w_EX_Rs2_Data),
        .i_Imm(w_EX_Imm), .i_ALU_Op(w_EX_ALU_Op), .i_A_Sel(w_EX_A_Sel), .i_B_Sel(w_EX_B_Sel),
        .i_Funct3(w_EX_Funct3), .i_Unit(w_EX_Unit), .i_Sub_Op(w_EX_Sub_Op),
        .i_Illegal(w_EX_Illegal), .i_Pred(w_EX_Pred),
        .i_Fwd_Rs1(w_Fwd_Rs1), .i_Fwd_Rs2(w_Fwd_Rs2),
        .i_MEM_Data(w_MEM_Result), .i_WB_Data(w_WB_Result),
        .i_Hold(w_Hold), .i_Kill_MEM(w_Kill_MEM),
        .o_Rs1_Fwd(w_Rs1_Fwd), .o_Rs2_Fwd(w_Rs2_Fwd), .o_Addr(w_EX_Addr), .o_Mem_Go(w_Mem_Go),
        .o_Load(w_EX_Load),
        .o_Jalr(w_EX_Jalr), .o_Mispredict(w_EX_Mispredict), .o_Taken(w_EX_Taken),
        .o_EX_Busy(w_EX_Busy),
        .o_MEM_Valid(w_MEM_Valid), .o_MEM_PC(w_MEM_PC), .o_MEM_Instr(w_MEM_Instr),
        .o_MEM_Rd(w_MEM_Rd), .o_MEM_We(w_MEM_We), .o_MEM_Result(w_MEM_Result),
        .o_MEM_PC_Plus_4(w_MEM_PC4), .o_MEM_Funct3(w_MEM_Funct3), .o_MEM_Load(w_MEM_Load),
        .o_MEM_Store(w_MEM_Store), .o_MEM_Amo(w_MEM_Amo), .o_MEM_ALU_Op(w_MEM_ALU_Op),
        .o_MEM_Store_Data(w_MEM_Store_Data),
        .o_MEM_Unit(w_MEM_Unit), .o_MEM_Sub_Op(w_MEM_Sub_Op), .o_MEM_Illegal(w_MEM_Illegal),
        .o_MEM_Jump_Bad(w_MEM_Jump_Bad)
    );

    /* ---------- MEM ---------- */
    RVP_MEM #(.P_CODE_BYTES(P_CODE_BYTES)) u_mem (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_Valid(w_MEM_Valid), .i_PC(w_MEM_PC), .i_PC_Plus_4(w_MEM_PC4), .i_Instr(w_MEM_Instr),
        .i_Rd(w_MEM_Rd), .i_We(w_MEM_We), .i_Result(w_MEM_Result),
        .i_Funct3(w_MEM_Funct3), .i_Load(w_MEM_Load), .i_Store(w_MEM_Store),
        .i_LR(w_MEM_Unit == U_LSU && w_MEM_Sub_Op == S_LR), .i_SC(w_MEM_Unit == U_LSU && w_MEM_Sub_Op == S_SC),
        .i_Amo(w_MEM_Amo), .i_ALU_Op(w_MEM_ALU_Op), .i_Res_Clear(w_Trap | w_Mret_Go | w_Enter_Debug),
        .i_Store_Data(w_MEM_Store_Data), .i_EX_Addr(w_EX_Addr), .i_Mem_Go(w_Mem_Go),
        .o_Mem_Addr(o_Mem_Addr), .o_Mem_Write_Data(o_Mem_Write_Data), .o_Byte_Enable(o_Byte_Enable),
        .o_Mem_Write(o_Mem_Write), .o_Mem_Read(o_Mem_Read), .o_Access_W(o_Access_W),
        .o_Load_Done(o_Load_Done), .o_Bus_Lock(o_Bus_Lock), .o_Atomic(o_Atomic),
        .i_Mem_Read_Data(i_Mem_Read_Data), .i_Mem_Ready(i_Mem_Ready),
        .i_Hold(w_Hold), .i_No_Access(w_No_Access), .i_Trap(w_Stop),
        .i_CSR(w_MEM_CSR), .i_CSR_Rdata(w_CSR_Rdata),
        .o_Mem_Busy(w_Mem_Busy), .o_Code_Store(w_Code_Store),
        .o_Misaligned_Load(w_Mis_Load), .o_Misaligned_Store(w_Mis_Store),
        .o_WB_Valid(w_WB_Valid), .o_WB_PC(w_WB_PC), .o_WB_Instr(w_WB_Instr),
        .o_WB_Rd(w_WB_Rd), .o_WB_We(w_WB_We), .o_WB_Result(w_WB_Result),
        .o_WB_Store(w_WB_Store), .o_WB_Mem_Addr(w_WB_Mem_Addr), .o_WB_Mem_Data(w_WB_Mem_Data),
        .o_WB_Mem_BE(w_WB_Mem_BE)
    );

    /* ---------- control ---------- */
    RVP_HAZARD u_hazard (
        .i_Jump_ID(w_Jump_ID), .i_ID_Rs1(w_ID_Rs1_Read), .i_ID_Rs2(w_ID_Rs2_Read),
        .i_EX_Rs1(w_EX_Valid ? w_EX_Rs1 : 5'd0), .i_EX_Rs2(w_EX_Valid ? w_EX_Rs2 : 5'd0),
        .i_EX_Load(w_EX_Load), .i_EX_Rd(w_EX_Rd),
        .i_EX_Jalr(w_EX_Jalr), .i_EX_Mispredict(w_EX_Mispredict), .i_EX_Taken(w_EX_Taken),
        .i_EX_Busy(w_EX_Busy),
        .i_MEM_We(w_MEM_We), .i_MEM_Rd(w_MEM_Rd), .i_MEM_Busy(w_Mem_Busy), .i_MEM_Wait(w_Wfi_Wait),
        .i_MEM_Debug(w_Enter_Debug | o_Halted),
        .i_MEM_Trap(w_Trap), .i_MEM_Mret(w_Mret_Go), .i_MEM_Restart(w_Restart),
        .i_WB_We(w_WB_We), .i_WB_Rd(w_WB_Rd),
        .o_Fwd_Rs1(w_Fwd_Rs1), .o_Fwd_Rs2(w_Fwd_Rs2),
        .o_Redirect(w_Redirect), .o_PC_Base_Sel(w_PC_Base_Sel), .o_PC_Off_Sel(w_PC_Off_Sel),
        .o_PC_Next_Sel(w_PC_Next_Sel), .o_PC_Clear_0(w_PC_Clear_0),
        .o_Kill_EX(w_Kill_EX), .o_Kill_MEM(w_Kill_MEM), .o_Stall_ID(w_Stall_ID), .o_Hold(w_Hold),
        .o_Hold_EX(w_Hold_EX)
    );

    /* ---------- commit point: CSRs and traps in MEM ---------- */
    wire        w_MEM_Sys = w_MEM_Valid && (w_MEM_Unit == U_SYS);
    assign      w_MEM_CSR = w_MEM_Valid && (w_MEM_Unit == U_CSR);
    wire        w_Ecall   = w_MEM_Sys && (w_MEM_Sub_Op == S_ECALL);
    wire        w_Ebreak  = w_MEM_Sys && (w_MEM_Sub_Op == S_EBREAK);
    wire        w_Mret    = w_MEM_Sys && (w_MEM_Sub_Op == S_MRET);
    wire        w_Wfi     = w_MEM_Sys && (w_MEM_Sub_Op == S_WFI);
    wire [2:0]  w_MEM_F3  = w_MEM_Instr[14:12];
    wire        w_CSR_Src_Zero = (w_MEM_Instr[19:15] == 5'd0);

    /* first clock of an instruction in MEM: MEM/WB took a new one */
    reg r_MEM_First;
    always @(posedge i_Clk or posedge i_Rst)
        if (i_Rst) r_MEM_First <= 1'b1;
        else       r_MEM_First <= !w_Hold;

    /* ---------- debug: RVDB_CSR and the debug port, as RV_CORE ---------- */
    wire        w_CSR_Illegal, w_IRQ_Wake;
    wire        w_Halt_Now, w_Ebreak_Debug, w_Resume, w_IRQ_Mask, w_Dbg_Wake;
    wire        w_Dbg_CSR_Hit, w_Halt_Go, w_Enter_Ebreak, w_Trap_Any;
    wire [31:0] w_Dpc, w_Dbg_CSR_Rdata;
    reg         r_Halted;
    assign      o_Halted = r_Halted;

    /* while halted the CSR file sees the debugger number all the time, so
       o_Dbg_Err is ready before the access. A read uses RS with source 0
       so read only CSRs read fine, a write uses RW. */
    wire        w_Dbg_File = w_Dbg_CSR & ~w_Dbg_CSR_Hit;
    wire [11:0] w_CF_Addr = o_Halted ? i_Dbg_Regno[11:0] : w_MEM_Instr[31:20];
    wire        w_CF_Acc  = o_Halted ? w_Dbg_File : w_MEM_CSR;
    wire [1:0]  w_CF_Op   = o_Halted ? (i_Dbg_Write ? 2'b01 : 2'b10) : w_MEM_F3[1:0];
    wire        w_CF_Zero = o_Halted ? ~i_Dbg_Write : w_CSR_Src_Zero;
    wire        w_CF_Com  = o_Halted ? (w_Dbg_Wr & w_Dbg_File) : (w_MEM_CSR & ~w_Stop);
    wire [31:0] w_CF_WD   = o_Halted ? i_Dbg_Wdata : w_MEM_Store_Data;

    /* halt before the MEM instruction runs, in its first clock (as an
       interrupt is taken, and before it); or an EBREAK that halts */
    assign w_Halt_Go      = w_MEM_Valid && r_MEM_First && w_Halt_Now;
    assign w_Snoop_Go     = w_MEM_Valid && r_MEM_First && r_Snoop && !w_Halt_Go;
    assign w_Enter_Ebreak = w_Ebreak && w_Ebreak_Debug && !w_Trap_Any && !w_Halt_Go && !w_Snoop_Go;
    assign w_Enter_Debug  = w_Halt_Go | w_Enter_Ebreak;
    assign w_Stop         = w_Trap | w_Enter_Debug | w_Snoop_Go;   /* the MEM instruction does not run */

    always @(posedge i_Clk or posedge i_Rst)
        if (i_Rst)              r_Halted <= 1'b0;
        else if (w_Enter_Debug) r_Halted <= 1'b1;
        else if (w_Resume)      r_Halted <= 1'b0;

    RVDB_CSR u_dbg (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_PC(w_MEM_PC), .i_Priv_M(1'b1), .i_PC_Write((w_MEM_Valid & ~w_Hold & ~w_Stop) | w_Trap),
        .i_Enter_Debug(w_Enter_Debug), .i_Enter_Ebreak(w_Enter_Ebreak), .i_Halted(o_Halted),
        .i_Halt_Req(i_Dbg_Halt_Req), .i_Resume_Req(i_Dbg_Resume_Req),
        .i_CSR_Addr(i_Dbg_Regno[11:0]), .i_CSR_Wdata(i_Dbg_Wdata), .i_CSR_Write(w_Dbg_Wr & w_Dbg_CSR),
        .o_CSR_Rdata(w_Dbg_CSR_Rdata), .o_CSR_Hit(w_Dbg_CSR_Hit),
        .o_Halt_Now(w_Halt_Now), .o_Ebreak_Debug(w_Ebreak_Debug), .o_Resume(w_Resume),
        .o_Dpc(w_Dpc), .o_Resume_Priv_M(), .o_IRQ_Mask(w_IRQ_Mask), .o_Dbg_Wake(w_Dbg_Wake)
    );

    wire [31:0] w_Mtvec, w_Mepc, w_Mie, w_Mip, w_IRQ_Ready;
    wire [31:0] w_Trap_Cause, w_Trap_Value, w_Mtvec_Target;

    RV_CSR_FILE u_csr (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_CSR_Addr(w_CF_Addr), .i_CSR_Access(w_CF_Acc), .i_CSR_Op(w_CF_Op),
        .i_CSR_Src_Zero(w_CF_Zero), .i_CSR_Commit(w_CF_Com),
        .i_CSR_Wdata(w_CF_WD),
        .i_Trap_Take(w_Trap), .i_Trap_Cause(w_Trap_Cause), .i_Trap_PC(w_MEM_PC),
        .i_Trap_Value(w_Trap_Value), .i_Mret(w_Mret_Go), .i_IRQ_Hw(i_IRQ_Hw),
        .o_CSR_Rdata(w_CSR_Rdata), .o_CSR_Illegal(w_CSR_Illegal),
        .o_Mtvec(w_Mtvec), .o_Mepc(w_Mepc), .o_MIE_Global(), .o_Mie(w_Mie), .o_Mip(w_Mip),
        .o_IRQ_Ready(w_IRQ_Ready)
    );

    /* fetch fault of the instruction in MEM: outside the code SRAM */
    wire w_Fetch_Fault = w_MEM_Valid && (w_MEM_PC >= P_CODE_BYTES);

    wire w_Chk_IRQ = w_MEM_Valid && r_MEM_First;
    wire [31:0] w_IRQ_Ready_Run = w_IRQ_Mask ? 32'b0 : w_IRQ_Ready;   /* stepping, stepie 0 */
    wire w_Access_R = w_MEM_Valid && w_MEM_Load;
    wire w_Access_W = w_MEM_Valid && (w_MEM_Store || w_MEM_Amo);   /* an AMO is checked as a store */

    RV_TRAP u_trap (
        .i_Chk_IRQ(w_Chk_IRQ), .i_Chk_Decode(w_MEM_Valid), .i_Chk_Jump(w_MEM_Valid & w_MEM_Jump_Bad),
        .i_Access_R(w_Access_R), .i_Access_W(w_Access_W),
        .i_Fetch_Fault(w_Fetch_Fault),
        .i_Illegal(w_MEM_Illegal), .i_CSR_Illegal(w_CSR_Illegal),
        .i_Ecall(w_Ecall), .i_Ebreak(w_Ebreak & ~w_Ebreak_Debug),
        .i_Jump_Target(w_MEM_Result), .i_Target_1(1'b1),
        .i_Misaligned_Load(w_Mis_Load), .i_Misaligned_Store(w_Mis_Store),
        .i_Bus_Error(i_Bus_Error), .i_Mem_Addr(o_Mem_Addr), .i_PC(w_MEM_PC), .i_Instruction(w_MEM_Instr),
        .i_IRQ_Ready(w_IRQ_Ready_Run), .i_Mie(w_Mie), .i_Mip(w_Mip), .i_Mtvec(w_Mtvec),
        .o_Trap(w_Trap_Any),
        .o_Trap_Cause(w_Trap_Cause), .o_Trap_Value(w_Trap_Value),
        .o_Mtvec_Target(w_Mtvec_Target), .o_IRQ_Wake(w_IRQ_Wake)
    );

    /* a halt wins over every trap of the MEM instruction: it never ran */
    assign w_Trap = w_Trap_Any & ~w_Halt_Go & ~w_Snoop_Go;

    /* a trap or halt known without the bus: no data strobe goes out */
    assign w_No_Access = w_Halt_Go || w_Snoop_Go || (w_Chk_IRQ && w_IRQ_Ready_Run != 32'b0) || w_Fetch_Fault ||
                         (w_MEM_Valid && (w_MEM_Illegal || w_MEM_Jump_Bad)) ||
                         w_Mis_Load || w_Mis_Store;

    assign w_Mret_Go    = w_Mret && !w_Stop;
    assign w_CSR_Write  = w_MEM_CSR && !w_Stop && (w_MEM_F3[1:0] == 2'b01 || !w_CSR_Src_Zero);
    assign w_Wfi_Wait   = w_Wfi && !w_Stop && !w_IRQ_Wake && !w_Dbg_Wake;
    assign w_Restart    = w_Code_Store | w_CSR_Write | w_Snoop_Go;
    assign w_Restart_PC = (w_Enter_Debug | o_Halted) ? w_Dpc : w_Trap ? w_Mtvec_Target :
                          w_Mret_Go ? w_Mepc : w_Snoop_Go ? w_MEM_PC : w_MEM_PC4;

    /* set by a write of another master; cleared once fetch starts again
       for any reason (a write in that same clock still counts) */
    always @(posedge i_Clk) begin
        if (i_Rst) r_Snoop <= 1'b0;
        else       r_Snoop <= i_Code_Snoop |
                              (r_Snoop & ~(w_Restart | w_Trap | w_Mret_Go | w_Enter_Debug | o_Halted));
    end

    /* ---------- debug port outputs ---------- */
    assign o_Access_X   = 1'b0;
    assign o_Dbg_Rdata  = w_Dbg_GPR ? w_Rs1_Data : (w_Dbg_CSR_Hit ? w_Dbg_CSR_Rdata : w_CSR_Rdata);
    assign o_Dbg_Err    = !o_Halted || !(w_Dbg_GPR || w_Dbg_CSR) ||
                          (w_Dbg_CSR && !w_Dbg_CSR_Hit && w_CSR_Illegal);
    assign o_Dbg_PC     = o_Halted ? w_Dpc : w_MEM_PC;
    assign o_Dbg_State  = o_Halted ? 4'd8 : w_Wfi_Wait ? 4'd7 :
                          w_Trap ? 4'd11 : {3'b0, w_MEM_Valid};

    /* ---------- retire trace, the same wires as RV_CORE ---------- */
    // Probe names the chip testbenches share with RV_CORE: the instruction
    // at the commit point.
    wire [31:0] w_PC           = w_MEM_PC;
    wire [31:0] w_Instruction  = w_MEM_Instr;

    wire        w_Tr_Valid     = w_WB_Valid;
    wire [31:0] w_Tr_PC        = w_WB_PC;
    wire [31:0] w_Tr_Instr     = w_WB_Instr;
    wire [4:0]  w_Tr_Rd        = w_WB_We ? w_WB_Rd : 5'd0;
    wire [31:0] w_Tr_Rd_Data   = w_WB_We ? w_RF_Write_Data : 32'd0;
    wire        w_Tr_Mem_Wr    = w_WB_Store;
    wire [31:0] w_Tr_Mem_Addr  = w_WB_Mem_Addr;
    wire [31:0] w_Tr_Mem_Data  = w_WB_Mem_Data;
    wire [3:0]  w_Tr_Mem_BE    = w_WB_Mem_BE;
    wire        w_Tr_Commit    = w_MEM_Valid && !w_Hold && !w_Stop;
    wire        w_Tr_Trap      = w_Trap;
    wire [31:0] w_Tr_Cause     = w_Trap_Cause;
    wire [31:0] w_Tr_Epc       = w_MEM_PC;
    wire [31:0] w_Tr_Tval      = w_Trap_Value;
    wire        w_Tr_Halt      = w_Enter_Debug;
    wire [31:0] w_Tr_Halt_PC   = w_MEM_PC;
    wire        w_Tr_Resume    = w_Resume;
    wire [31:0] w_Tr_Resume_PC = w_Dpc;

endmodule
