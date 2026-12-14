// Quarter-cycle phase bridge for the Tang Nano 20K embedded SDRAM clock.
//
// The SH7709 BSC changes its SDRAM command/address outputs on the CKIO rising
// edge. Sampling the SDRAM on that same edge gives effectively zero output
// setup time. The board PLL exposes clk_core_phase at 180 degrees from the
// 64.8 MHz core clock. Sampling CKIO on that phase clock delays the 32.4 MHz
// SDRAM clock by 7.716 ns: one quarter of the CKIO period.
//
// This is a same-source, PLL-related clock crossing, not an asynchronous
// synchronizer. Do not replace clk_phase with an unrelated clock.
module jornada_sh7709s_sdram_clock (
    input  wire i_CLK_PHASE,
    input  wire i_RESET,
    input  wire i_CKIO,
    output reg  o_SDRAM_CLK
);
    always @(posedge i_CLK_PHASE or posedge i_RESET) begin
        if (i_RESET)
            o_SDRAM_CLK <= 1'b1;
        else
            o_SDRAM_CLK <= i_CKIO;
    end
endmodule
