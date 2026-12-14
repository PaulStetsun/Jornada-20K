`timescale 1ns/1ps
module tb_jornada_sdram_clock;
    reg clk_core = 1'b0;
    reg clk_core_phase = 1'b1; // 180 degrees from clk_core
    reg reset = 1'b0;
    reg bsc_ckio = 1'b1;
    wire sdram_clk;

    always #5 clk_core = ~clk_core;
    always #5 clk_core_phase = ~clk_core_phase;

    always @(posedge clk_core) begin
        if (!reset)
            bsc_ckio <= ~bsc_ckio;
    end

    jornada_sh7709s_sdram_clock dut (
        .i_CLK_PHASE(clk_core_phase),
        .i_RESET(reset),
        .i_CKIO(bsc_ckio),
        .o_SDRAM_CLK(sdram_clk)
    );

    initial begin
        // Assert and then release reset so the asynchronous reset edge is real.
        #1 reset = 1'b1;
        #1 reset = 1'b0;
        #1;
        if (sdram_clk !== 1'b1)
            $fatal(1, "SDRAM clock must be parked high during reset");

        // CKIO changes at the core edge; SDRAM clock must not change until
        // the opposite-phase sampling edge, 5 ns later.
        @(posedge clk_core);
        #1;
        if (bsc_ckio !== 1'b0 || sdram_clk !== 1'b1)
            $fatal(1, "SDRAM clock was not delayed from CKIO rising/falling edge");

        @(posedge clk_core_phase);
        #1;
        if (sdram_clk !== bsc_ckio)
            $fatal(1, "SDRAM clock did not follow CKIO on the phase edge");

        @(posedge clk_core);
        #1;
        if (bsc_ckio !== 1'b1 || sdram_clk !== 1'b0)
            $fatal(1, "Second CKIO transition was not delayed");

        @(posedge clk_core_phase);
        #1;
        if (sdram_clk !== 1'b1)
            $fatal(1, "SDRAM clock did not track second phase sample");

        $display("PASS: SDRAM clock is a quarter-CKIO-period delayed copy");
        $finish;
    end

    initial begin
        #1000;
        $fatal(1, "timeout waiting for SDRAM phase-clock test");
    end
endmodule
