// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RVP_MEM
// MEM of the pipeline core: the data port, through RV_MEM (unchanged from
// the FSM core), and the MEM/WB register.
//
// Address  RV_MEM's address register is the EX/MEM address flop: it takes
// the EX ALU result on i_Mem_Go, as a load or store moves into MEM. So
// the bus gets its address from a flip-flop, as in the FSM core.
//
// Load  o_Mem_Read while a load is in MEM. RV_BUS keeps ready low for the
// first clock of a data SRAM read (RVP_HAZARD freezes the pipeline) and
// raises it the next, with the data out of the macro for half a clock. A
// load from the code SRAM waits two clocks: port 0 there gets its request
// from a register in RV_BUS.
// That clock RV_MEM picks the byte or halfword, extends it and keeps it
// in its MDR flop (i_Load_Latch), which is the load half of MEM/WB.
//
// Store  o_Mem_Write while a store is in MEM, one clock unless the bus
// waits. RV_MEM makes the byte enables and copies the data into every
// lane. A store to the code SRAM (0x0000_0000 to 0x0000_1FFF) takes two
// clocks, the macro writes at the end of the second, the one with ready.
// It raises o_Code_Store as it ends: the younger instructions were
// fetched before the store, so fetch starts again at its PC + 4
// (RVP_HAZARD).
//
// An instruction in MEM is never on a wrong path (redirects come from EX
// and ID, which hold younger ones), so every access here is real and
// happens once: a UART or SPI read is safe.
//
// Traps (step 3)  MEM is the commit point. i_No_Access is high when the
// instruction traps for a reason known without the bus (an interrupt, an
// exception from an earlier stage, misaligned): no strobe goes out.
// A bus error (nothing answers) comes back with
// o_Access_W or o_Mem_Read up; i_Trap then keeps o_Mem_Write low, as
// RV_CONTROL_FSM does, so a faulting store writes nothing.
// o_Misaligned_Load and o_Misaligned_Store go to RV_TRAP.
//
// Atomics (step 4), as RV_CONTROL_FSM does them
//   LR   a load (i_Load); the reservation is set as it commits
//   SC   a store (i_Store), checked as one, but the write strobe only goes
//        out if RV_MEM o_SC_Ok; rd = o_SC_Result (0 stored, 1 not), a
//        late value; the reservation ends as it commits
//   AMO  two phases. r_Phase 0 reads, checked as a store (o_Access_W)
//        with o_Bus_Lock high, and the MDR takes the old value; the
//        pipeline is held even once ready comes. r_Phase 1 writes the old
//        value op rs2 (the AMO ALU below, op from i_ALU_Op, as RV_ALU),
//        then the AMO leaves MEM; rd = the MDR. Interrupts are only taken
//        in the first MEM clock, so none comes between read and write.
// o_Atomic is high for LR, SC and both steps of an AMO, so RV_BUS can refuse
// one outside the SRAM, where no macro carries out a read modify write.
// i_Res_Clear (a trap taken or MRET) ends the reservation, as on RV_CORE.
// RV_MEM's address register is the EX/MEM address flop, so o_SC_Ok
// looks at the SC in MEM. An SC that writes or an AMO write into the code
// SRAM restarts fetch, as a store does (o_Code_Store).
//
// MEM/WB  a bubble while the pipeline is held (i_Hold) or when the
// instruction traps (i_Trap). The rd value is the MDR for a load, the old
// CSR value for a CSR instruction (i_CSR, i_CSR_Rdata), else the EX
// result. The store address, data and byte enables go on to WB for the
// retire trace.

module RVP_MEM #(
    parameter [31:0] P_CODE_BYTES = 32'h0000_2000
) (
    input             i_Clk,
    input             i_Rst,
    /* EX/MEM register */
    input             i_Valid,
    input  [31:0]     i_PC,
    input  [31:0]     i_PC_Plus_4,
    input  [31:0]     i_Instr,
    input  [4:0]      i_Rd,
    input             i_We,
    input  [31:0]     i_Result,
    input  [2:0]      i_Funct3,
    input             i_Load,
    input             i_Store,
    input             i_LR,
    input             i_SC,
    input             i_Amo,
    input  [5:0]      i_ALU_Op,
    input             i_Res_Clear,
    input  [31:0]     i_Store_Data,
    /* address from EX */
    input  [31:0]     i_EX_Addr,
    input             i_Mem_Go,
    /* data port */
    output [31:0]     o_Mem_Addr,
    output [31:0]     o_Mem_Write_Data,
    output [3:0]      o_Byte_Enable,
    output            o_Mem_Write,
    output            o_Mem_Read,
    output            o_Access_W,
    output            o_Load_Done,
    output            o_Bus_Lock,
    output            o_Atomic,
    input  [31:0]     i_Mem_Read_Data,
    input             i_Mem_Ready,
    /* to RVP_HAZARD */
    input             i_Hold,
    input             i_No_Access,
    input             i_Trap,
    input             i_CSR,
    input  [31:0]     i_CSR_Rdata,
    output            o_Mem_Busy,
    output            o_Code_Store,
    output            o_Misaligned_Load,
    output            o_Misaligned_Store,
    /* MEM/WB register */
    output reg        o_WB_Valid,
    output reg [31:0] o_WB_PC,
    output reg [31:0] o_WB_Instr,
    output reg [4:0]  o_WB_Rd,
    output reg        o_WB_We,
    output [31:0]     o_WB_Result,
    output reg        o_WB_Store,
    output reg [31:0] o_WB_Mem_Addr,
    output reg [31:0] o_WB_Mem_Data,
    output reg [3:0]  o_WB_Mem_BE
);
    // RV_CODES BEGIN ALU
    /* ALU operations */
    localparam [5:0] ALU_ADD    = 6'd0;
    localparam [5:0] ALU_SUB    = 6'd1;
    localparam [5:0] ALU_AND    = 6'd2;
    localparam [5:0] ALU_OR     = 6'd3;
    localparam [5:0] ALU_XOR    = 6'd4;
    localparam [5:0] ALU_SLL    = 6'd5;
    localparam [5:0] ALU_SRL    = 6'd6;
    localparam [5:0] ALU_SRA    = 6'd7;
    localparam [5:0] ALU_SLT    = 6'd8;
    localparam [5:0] ALU_SLTU   = 6'd9;
    localparam [5:0] ALU_PASS_B = 6'd12;   // AMOSWAP
    localparam [5:0] ALU_ANDN   = 6'd13;   // Zbb
    localparam [5:0] ALU_ORN    = 6'd14;   // Zbb
    localparam [5:0] ALU_XNOR   = 6'd15;   // Zbb
    localparam [5:0] ALU_MIN    = 6'd16;   // Zbb and AMOMIN
    localparam [5:0] ALU_MAX    = 6'd17;   // Zbb and AMOMAX
    localparam [5:0] ALU_MINU   = 6'd18;   // Zbb and AMOMINU
    localparam [5:0] ALU_MAXU   = 6'd19;   // Zbb and AMOMAXU
    localparam [5:0] ALU_ROL    = 6'd20;   // Zbb
    localparam [5:0] ALU_ROR    = 6'd21;   // Zbb, also rori
    localparam [5:0] ALU_SEXTB  = 6'd22;   // Zbb
    localparam [5:0] ALU_SEXTH  = 6'd23;   // Zbb
    localparam [5:0] ALU_ZEXTH  = 6'd24;   // Zbb
    localparam [5:0] ALU_REV8   = 6'd25;   // Zbb
    localparam [5:0] ALU_ORCB   = 6'd26;   // Zbb
    localparam [5:0] ALU_SH1A   = 6'd27;   // Zba
    localparam [5:0] ALU_SH2A   = 6'd28;   // Zba
    localparam [5:0] ALU_SH3A   = 6'd29;   // Zba
    localparam [5:0] ALU_BSET   = 6'd30;   // Zbs
    localparam [5:0] ALU_BCLR   = 6'd31;   // Zbs
    localparam [5:0] ALU_BINV   = 6'd32;   // Zbs
    localparam [5:0] ALU_BEXT   = 6'd33;   // Zbs
    localparam [5:0] ALU_CLZ    = 6'd34;   // Zbb
    localparam [5:0] ALU_CTZ    = 6'd35;   // Zbb
    localparam [5:0] ALU_CPOP   = 6'd36;   // Zbb
    // RV_CODES END
    // RV_CODES BEGIN ADDR
    /* Memory address */
    localparam [1:0] ADDR_PC  = 2'd0;   // fetch
    localparam [1:0] ADDR_REG = 2'd1;   // the address register, loads stores and atomics
    localparam [1:0] ADDR_PCN = 2'd3;   // PC + 4, the prefetch
    // RV_CODES END

    wire w_Load   = i_Valid & i_Load;              /* load or LR */
    wire w_Store  = i_Valid & i_Store;             /* store or SC */
    wire w_Amo    = i_Valid & i_Amo;
    reg  r_Phase;                                  /* AMO: 0 read, 1 write */
    wire w_Amo_Rd = w_Amo & ~r_Phase;
    wire w_Amo_Wr = w_Amo &  r_Phase;

    wire [31:0] w_Load_Data, w_SC_Result, w_Amo_Result;
    wire        w_Mis_Load, w_Mis_Store, w_SC_Ok;

    /* the strobes that go out */
    wire w_Read  = (w_Load | w_Amo_Rd) & ~i_No_Access;
    wire w_Acc_W = (w_Store | w_Amo) & ~i_No_Access;                 /* checked as a store */
    wire w_Write = ((w_Store & (~i_SC | w_SC_Ok)) | w_Amo_Wr) & ~i_No_Access;

    /* the address goes in on i_Rs1_Data (i_Addr_Rs1), so i_ALU_Result is
       free for the AMO store value, as on RV_CORE */
    RV_MEM u_mem (
        .i_Clk(i_Clk), .i_Rst(i_Rst),
        .i_PC(32'b0), .i_PC_Plus_4(32'b0), .i_ALU_Result(w_Amo_Result), .i_Rs1_Data(i_EX_Addr),
        .i_Rs2_Data(i_Store_Data), .i_Funct3(i_Funct3),
        .i_Addr_Sel(ADDR_REG), .i_Addr_Load(i_Mem_Go), .i_Addr_Rs1(1'b1),
        .i_Access_R(w_Load), .i_Access_W(w_Store | w_Amo),
        .i_Load_Latch(w_Read & i_Mem_Ready), .i_Store_AMO(w_Amo_Wr),
        .i_Mem_Read_Data(i_Mem_Read_Data),
        .i_LR_Set(w_Load & i_LR & ~i_Hold & ~i_Trap),
        .i_SC_Done(w_Store & i_SC & ~i_Hold & ~i_Trap),
        .i_Res_Clear(i_Res_Clear),
        .o_Mem_Addr(o_Mem_Addr), .o_Mem_Write_Data(o_Mem_Write_Data), .o_Byte_Enable(o_Byte_Enable),
        .o_Load_Data(w_Load_Data), .o_Misaligned_Load(w_Mis_Load), .o_Misaligned_Store(w_Mis_Store),
        .o_SC_Ok(w_SC_Ok), .o_SC_Result(w_SC_Result)
    );

    /* the AMO ALU: old value (the MDR) op rs2, the nine AMO ops of RV_ALU */
    reg [31:0] t_Amo;
    always @(*) begin
        case (i_ALU_Op)
            ALU_ADD:  t_Amo = w_Load_Data + i_Store_Data;
            ALU_AND:  t_Amo = w_Load_Data & i_Store_Data;
            ALU_OR:   t_Amo = w_Load_Data | i_Store_Data;
            ALU_XOR:  t_Amo = w_Load_Data ^ i_Store_Data;
            ALU_MIN:  t_Amo = ($signed(w_Load_Data) < $signed(i_Store_Data)) ? w_Load_Data : i_Store_Data;
            ALU_MAX:  t_Amo = ($signed(w_Load_Data) < $signed(i_Store_Data)) ? i_Store_Data : w_Load_Data;
            ALU_MINU: t_Amo = (w_Load_Data < i_Store_Data) ? w_Load_Data : i_Store_Data;
            ALU_MAXU: t_Amo = (w_Load_Data < i_Store_Data) ? i_Store_Data : w_Load_Data;
            default:  t_Amo = i_Store_Data;                              /* ALU_PASS_B, swap */
        endcase
    end
    assign w_Amo_Result = t_Amo;

    assign o_Mem_Read  = w_Read;
    assign o_Mem_Write = w_Write & ~i_Trap;
    assign o_Access_W  = w_Acc_W;
    assign o_Load_Done = w_Read & i_Mem_Ready;
    assign o_Bus_Lock  = w_Amo_Rd;
    /* LR, SC and both steps of an AMO: the bus decides whether the region takes them */
    assign o_Atomic    = i_Valid & (i_Amo | i_LR | i_SC);
    /* an AMO read holds the pipeline until its write. A trap ends the
       access whatever ready says, as on RV_CORE: a bus error can come in
       the first clock of a code SRAM read, before ready */
    assign o_Mem_Busy  = (((w_Read | w_Acc_W) & ~i_Mem_Ready) | (w_Amo_Rd & ~i_No_Access)) & ~i_Trap;
    assign o_Misaligned_Load  = w_Mis_Load;
    assign o_Misaligned_Store = w_Mis_Store;

    always @(posedge i_Clk or posedge i_Rst)
        if (i_Rst)                                          r_Phase <= 1'b0;
        else if (w_Amo_Rd & ~i_No_Access & ~i_Trap & i_Mem_Ready) r_Phase <= 1'b1;
        else if (~i_Hold | i_Trap)                          r_Phase <= 1'b0;   /* it left MEM */

    /* a write into the code SRAM, ending this clock */
    assign o_Code_Store = o_Mem_Write & i_Mem_Ready & (o_Mem_Addr < P_CODE_BYTES);

    reg        r_WB_Load;
    reg [31:0] r_WB_Result;
    assign o_WB_Result = r_WB_Load ? w_Load_Data : r_WB_Result;

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            o_WB_Valid    <= 1'b0;
            o_WB_PC       <= 32'b0;
            o_WB_Instr    <= 32'h0000_0013;
            o_WB_Rd       <= 5'b0;
            o_WB_We       <= 1'b0;
            r_WB_Load     <= 1'b0;
            r_WB_Result   <= 32'b0;
            o_WB_Store    <= 1'b0;
            o_WB_Mem_Addr <= 32'b0;
            o_WB_Mem_Data <= 32'b0;
            o_WB_Mem_BE   <= 4'b0;
        end
        else begin
            o_WB_Valid    <= i_Valid && !i_Hold && !i_Trap;
            o_WB_PC       <= i_PC;
            o_WB_Instr    <= i_Instr;
            o_WB_Rd       <= i_Rd;
            o_WB_We       <= i_Valid && !i_Hold && !i_Trap && i_We;
            r_WB_Load     <= w_Load | w_Amo;
            r_WB_Result   <= (i_SC & w_Store) ? w_SC_Result : i_CSR ? i_CSR_Rdata : i_Result;
            o_WB_Store    <= o_Mem_Write && !i_Hold;
            o_WB_Mem_Addr <= o_Mem_Addr;
            o_WB_Mem_Data <= o_Mem_Write_Data;
            o_WB_Mem_BE   <= o_Byte_Enable;
        end
    end

endmodule
