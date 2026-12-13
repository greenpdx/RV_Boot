// verilator lint_off UNUSED
// verilator lint_off PINCONNECTEMPTY
// RVDB_JTAG_TAP
// IEEE 1149.1 TAP controller, all in the TCK clock domain.
// 16 state machine, 5 bit instruction register, BYPASS and IDCODE inside.
// Other data registers live outside, this block tells them when to
// capture, shift and update and which one is selected.
//
// Instructions (IR, 5 bits, reset value IDCODE)
//   0x01  IDCODE   32 bits, P_IDCODE (bit 0 must be 1)
//   0x10  DTMCS    outside, RVDB_DTM
//   0x11  DMI      outside, RVDB_DTM
//   0x12  SNAP     outside, RVDB_DTM
//   0x1F  BYPASS   1 bit, any other code also selects BYPASS
//
// Outside data registers
//   o_IR             the current instruction
//   o_Capture_DR     high for the TCK edge that leaves Capture-DR, load
//                    the register from its source then
//   o_Shift_DR       high in Shift-DR, shift on each rising TCK, the bit
//                    that leaves goes to i_DR_TDO, take TDI from i_TDI
//   o_Update_DR      high for the TCK edge that leaves Update-DR, act on
//                    the shifted value then
//   o_Update_IR      high for the TCK edge that leaves Update-IR
//   i_DR_TDO         bit 0 of the selected outside register
//
// TDO changes on the falling TCK edge, as the standard says. TRST_N is
// not used, five TCK with TMS high reset the TAP (Test-Logic-Reset). The
// system reset also resets the TAP so it starts in a known state.
// Every register here uses TCK only. RVDB_DTM crosses into the core clock.

module RVDB_JTAG_TAP #(
    parameter [31:0] P_IDCODE = 32'h1525_6001
) (
    input        i_TCK,
    input        i_Rst,
    input        i_TMS,
    input        i_TDI,
    input        i_DR_TDO,
    output reg   o_TDO,
    output       o_TDO_En,
    output [4:0] o_IR,
    output       o_Capture_DR,
    output       o_Shift_DR,
    output       o_Update_DR,
    output       o_Update_IR,
    output       o_Test_Reset
);
    localparam [3:0] TLR  = 4'd0,  RTI  = 4'd1,
                     SDRS = 4'd2,  CDR  = 4'd3,  SDR  = 4'd4,  E1DR = 4'd5,
                     PDR  = 4'd6,  E2DR = 4'd7,  UDR  = 4'd8,
                     SIRS = 4'd9,  CIR  = 4'd10, SIR  = 4'd11, E1IR = 4'd12,
                     PIR  = 4'd13, E2IR = 4'd14, UIR  = 4'd15;

    localparam [4:0] I_IDCODE = 5'h01, I_BYPASS = 5'h1F;
    localparam [4:0] I_DTMCS = 5'h10, I_DMI = 5'h11, I_SNAP = 5'h12;

    reg [3:0]  r_State;
    reg [3:0]  t_Next;
    reg [4:0]  r_IR;
    reg [4:0]  r_IR_Shift;
    reg [31:0] r_ID;
    reg        r_Bypass;

    always @(*) begin
        case (r_State)
            TLR:  t_Next = i_TMS ? TLR  : RTI;
            RTI:  t_Next = i_TMS ? SDRS : RTI;
            SDRS: t_Next = i_TMS ? SIRS : CDR;
            CDR:  t_Next = i_TMS ? E1DR : SDR;
            SDR:  t_Next = i_TMS ? E1DR : SDR;
            E1DR: t_Next = i_TMS ? UDR  : PDR;
            PDR:  t_Next = i_TMS ? E2DR : PDR;
            E2DR: t_Next = i_TMS ? UDR  : SDR;
            UDR:  t_Next = i_TMS ? SDRS : RTI;
            SIRS: t_Next = i_TMS ? TLR  : CIR;
            CIR:  t_Next = i_TMS ? E1IR : SIR;
            SIR:  t_Next = i_TMS ? E1IR : SIR;
            E1IR: t_Next = i_TMS ? UIR  : PIR;
            PIR:  t_Next = i_TMS ? E2IR : PIR;
            E2IR: t_Next = i_TMS ? UIR  : SIR;
            default: t_Next = i_TMS ? SDRS : RTI;   /* UIR */
        endcase
    end

    wire w_Is_ID = (r_IR == I_IDCODE);
    wire w_Is_Ext = (r_IR == I_DTMCS) || (r_IR == I_DMI) || (r_IR == I_SNAP);

    always @(posedge i_TCK or posedge i_Rst) begin
        if (i_Rst) begin
            r_State    <= TLR;
            r_IR       <= I_IDCODE;
            r_IR_Shift <= 5'b0;
            r_ID       <= 32'b0;
            r_Bypass   <= 1'b0;
        end
        else begin
            r_State <= t_Next;
            if (t_Next == TLR) r_IR <= I_IDCODE;        /* IDCODE as soon as the TAP enters reset */
            case (r_State)
                CIR: r_IR_Shift <= 5'b00001;                 /* 1149.1, ends in 01 */
                SIR: r_IR_Shift <= {i_TDI, r_IR_Shift[4:1]};
                UIR: r_IR <= r_IR_Shift;
                CDR: begin
                    r_ID     <= P_IDCODE;
                    r_Bypass <= 1'b0;
                end
                SDR: begin
                    r_ID     <= {i_TDI, r_ID[31:1]};
                    r_Bypass <= i_TDI;
                end
                default: ;
            endcase
        end
    end

    /* TDO on the falling edge */
    wire w_Bit = (r_State == SIR) ? r_IR_Shift[0] :
                 w_Is_ID          ? r_ID[0] :
                 w_Is_Ext         ? i_DR_TDO : r_Bypass;
    always @(negedge i_TCK or posedge i_Rst) begin
        if (i_Rst) o_TDO <= 1'b0;
        else       o_TDO <= w_Bit;
    end

    reg r_TDO_En;
    always @(negedge i_TCK or posedge i_Rst) begin
        if (i_Rst) r_TDO_En <= 1'b0;
        else       r_TDO_En <= (r_State == SIR) || (r_State == SDR);
    end

    assign o_TDO_En     = r_TDO_En;
    assign o_IR         = r_IR;
    assign o_Capture_DR = (r_State == CDR);
    assign o_Shift_DR   = (r_State == SDR);
    assign o_Update_DR  = (r_State == UDR);
    assign o_Update_IR  = (r_State == UIR);
    assign o_Test_Reset = (r_State == TLR);

endmodule
