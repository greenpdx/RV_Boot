// RV_DMA_FLASH
// Byte engine for the SPI flash pins, used by RV_DMA. SPI mode 0, MSB
// first. Each SCK half period is P_DIV + 1 clocks.
//
//   i_Go       one clock, starts a byte when o_Busy is low. CS goes low
//              if it was high and stays low across bytes.
//   i_Tx       byte to send, taken with i_Go
//   i_Last     taken with i_Go, CS goes high when this byte ends
//   i_Release  one clock while no byte runs, CS goes high (ends a
//              command early, for example after an error)
//   o_Done     one clock when a byte has ended, o_Rx holds the byte read
//   o_Busy     a byte runs, or CS went high less than P_DIV + 2 clocks
//              ago (the CS high time the flash needs between commands)
//
// MOSI holds the bit before each rising edge, MISO is sampled on the
// rising edge, MOSI moves on the falling edge. SCK idles low.

module RV_DMA_FLASH #(
    parameter [15:0] P_DIV = 16'd0
) (
    input        i_Clk,
    input        i_Rst,
    input        i_Go,
    input  [7:0] i_Tx,
    input        i_Last,
    input        i_Release,
    input        i_MISO,
    output       o_SCK,
    output       o_CS_N,
    output       o_MOSI,
    output       o_Busy,
    output       o_Done,
    output [7:0] o_Rx
);
    reg        r_Run, r_Sck, r_Cs_N, r_Last, r_Done;
    reg [15:0] r_Half, r_Hold;
    reg [3:0]  r_Edge;
    reg [7:0]  r_Out, r_In;

    wire w_Tick = r_Run && (r_Half == 16'd0);
    wire w_Busy = r_Run || (r_Hold != 16'd0);

    always @(posedge i_Clk or posedge i_Rst) begin
        if (i_Rst) begin
            r_Run  <= 1'b0;
            r_Sck  <= 1'b0;
            r_Cs_N <= 1'b1;
            r_Last <= 1'b0;
            r_Done <= 1'b0;
            r_Half <= 16'd0;
            r_Hold <= 16'd0;
            r_Edge <= 4'd0;
            r_Out  <= 8'd0;
            r_In   <= 8'd0;
        end
        else begin
            r_Done <= 1'b0;
            if (r_Hold != 16'd0)
                r_Hold <= r_Hold - 16'd1;

            if (i_Go && !w_Busy) begin
                r_Run  <= 1'b1;
                r_Cs_N <= 1'b0;
                r_Out  <= i_Tx;
                r_Last <= i_Last;
                r_Half <= P_DIV;
                r_Edge <= 4'd0;
                r_Sck  <= 1'b0;
            end
            else if (i_Release && !r_Run && !r_Cs_N) begin
                r_Cs_N <= 1'b1;
                r_Hold <= P_DIV + 16'd1;
            end

            if (r_Run) begin
                if (r_Half != 16'd0)
                    r_Half <= r_Half - 16'd1;
                else
                    r_Half <= P_DIV;
            end

            if (w_Tick) begin
                r_Edge <= r_Edge + 4'd1;
                if (!r_Edge[0]) begin
                    r_Sck <= 1'b1;
                    r_In  <= {r_In[6:0], i_MISO};
                end
                else begin
                    r_Sck <= 1'b0;
                    r_Out <= {r_Out[6:0], 1'b0};
                end
                if (r_Edge == 4'd15) begin
                    r_Run  <= 1'b0;
                    r_Done <= 1'b1;
                    if (r_Last) begin
                        r_Cs_N <= 1'b1;
                        r_Hold <= P_DIV + 16'd1;
                    end
                end
            end
        end
    end

    assign o_SCK  = r_Sck;
    assign o_CS_N = r_Cs_N;
    assign o_MOSI = r_Out[7];
    assign o_Busy = w_Busy;
    assign o_Done = r_Done;
    assign o_Rx   = r_In;
endmodule
