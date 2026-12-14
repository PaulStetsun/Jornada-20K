`timescale 1ns/1ps
module tb_jornada_sdram_pins;
    reg [25:0] bsc_a = 0;
    reg [31:0] bsc_d_o = 0;
    reg bsc_d_oe = 0;
    wire [31:0] bsc_d_i;
    reg bsc_cs3_n = 1;
    reg bsc_ras3l_n = 1;
    reg bsc_ras3u_n = 1;
    reg bsc_casl_n = 1;
    reg bsc_casu_n = 1;
    reg bsc_rd_wr = 1;
    reg [3:0] bsc_we_n = 4'hf;
    reg bsc_cke = 0;
    reg bsc_ckio = 0;
    tri [31:0] IO_sdram_dq;
    wire [10:0] O_sdram_addr;
    wire [1:0] O_sdram_ba;
    wire O_sdram_cs_n, O_sdram_ras_n, O_sdram_cas_n, O_sdram_wen_n;
    wire O_sdram_cke, O_sdram_clk;
    wire [3:0] O_sdram_dqm;

    jornada_sh7709s_sdram_pins dut (
        .bsc_a(bsc_a), .bsc_d_o(bsc_d_o), .bsc_d_oe(bsc_d_oe),
        .bsc_d_i(bsc_d_i),
        .bsc_cs3_n(bsc_cs3_n), .bsc_ras3l_n(bsc_ras3l_n),
        .bsc_ras3u_n(bsc_ras3u_n), .bsc_casl_n(bsc_casl_n),
        .bsc_casu_n(bsc_casu_n), .bsc_rd_wr(bsc_rd_wr),
        .bsc_we_n(bsc_we_n), .bsc_cke(bsc_cke), .bsc_ckio(bsc_ckio),
        .IO_sdram_dq(IO_sdram_dq), .O_sdram_addr(O_sdram_addr),
        .O_sdram_ba(O_sdram_ba), .O_sdram_cs_n(O_sdram_cs_n),
        .O_sdram_ras_n(O_sdram_ras_n), .O_sdram_cas_n(O_sdram_cas_n),
        .O_sdram_wen_n(O_sdram_wen_n), .O_sdram_cke(O_sdram_cke),
        .O_sdram_clk(O_sdram_clk), .O_sdram_dqm(O_sdram_dqm)
    );

    initial begin
        // SH A[12:2] -> SDRAM A[10:0]; SH A[15:14] -> SDRAM BA[1:0].
        bsc_a = 26'h2A5A_1234;
        #1;
        if (O_sdram_addr !== bsc_a[12:2])
            $fatal(1, "SDRAM address mapping failed: %h", O_sdram_addr);
        if (O_sdram_ba !== bsc_a[15:14])
            $fatal(1, "SDRAM bank mapping failed: %h", O_sdram_ba);

        bsc_cs3_n = 0;
        bsc_ras3l_n = 0;
        bsc_ras3u_n = 0;
        bsc_casl_n = 0;
        bsc_casu_n = 0;
        bsc_rd_wr = 0;
        bsc_we_n = 4'b1010;
        bsc_cke = 1;
        bsc_ckio = 1;
        #1;
        if ({O_sdram_cs_n,O_sdram_ras_n,O_sdram_cas_n,
             O_sdram_wen_n,O_sdram_cke,O_sdram_clk,O_sdram_dqm}
            !== {1'b0,1'b0,1'b0,1'b0,1'b1,1'b1,4'b1010})
            $fatal(1, "SDRAM control mapping failed");

        // FPGA drives DQ only during writes; reads release the bus.
        bsc_d_o = 32'h89ABCDEF;
        bsc_d_oe = 1;
        #1;
        if (IO_sdram_dq !== 32'h89ABCDEF || bsc_d_i !== 32'h89ABCDEF)
            $fatal(1, "SDRAM DQ output path failed");
        bsc_d_oe = 0;
        #1;
        if (IO_sdram_dq !== 32'bz)
            $fatal(1, "SDRAM DQ was not released for a read");

        $display("PASS: SH7709S BSC -> Tang Nano SDRAM pin mapping");
        $finish;
    end
endmodule
