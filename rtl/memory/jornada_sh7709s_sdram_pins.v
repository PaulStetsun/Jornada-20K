// SH7709S BSC -> Tang Nano 20K 32-bit SDR SDRAM pin adapter.
//
// Configuration contract:
//   - BSC MCR.AMX = 4'b0111 (512K x 32 per bank, 2K rows x 256 columns).
//   - BSC DRAMTP maps the selected SDRAM to area 3 (CS3).
//   - The lower 32-Mbyte SDRAM half is selected (RAS3L/CASL).
//   - BSC BCR2 selects a 32-bit SDRAM data bus.
//
// With AMX=0111, the SH7709S pin map is:
//   SH A[12:2] -> SDRAM A[10:0]
//   SH physical address pins A[14:13] -> SDRAM BA[1:0] (AMX=0111, 32-bit; except MRS/refresh/PALL)
//   RAS3L/CASL/CS3/RD_WR -> SDRAM RAS/CAS/CS/WE
//   WE[3:0] -> SDRAM DQM[3:0]
// The memory controller itself remains the native SH7709S BSC.
module jornada_sh7709s_sdram_pins (
    input  wire [25:0] bsc_a,
    input  wire [31:0] bsc_d_o,
    input  wire        bsc_d_oe,
    output wire [31:0] bsc_d_i,

    input  wire        bsc_cs3_n,
    input  wire        bsc_ras3l_n,
    input  wire        bsc_ras3u_n,
    input  wire        bsc_casl_n,
    input  wire        bsc_casu_n,
    input  wire        bsc_rd_wr,
    input  wire [3:0]  bsc_we_n,
    input  wire        bsc_cke,
    input  wire        sdram_clk,

    inout  wire [31:0] IO_sdram_dq,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire        O_sdram_cke,
    output wire        O_sdram_clk,
    output wire [3:0]  O_sdram_dqm
);
    assign IO_sdram_dq = bsc_d_oe ? bsc_d_o : 32'bz;
    assign bsc_d_i = IO_sdram_dq;

    assign O_sdram_addr = bsc_a[12:2];
    wire sdram_ras_n = bsc_ras3l_n & bsc_ras3u_n;
    wire sdram_cas_n = bsc_casl_n & bsc_casu_n;
    wire precharge_all = !sdram_ras_n && sdram_cas_n &&
                         !bsc_rd_wr && bsc_a[12];
    wire command_without_bank = !sdram_ras_n && !sdram_cas_n;
    assign O_sdram_ba = (command_without_bank || precharge_all)
                      ? 2'b00 : bsc_a[14:13];

    assign O_sdram_cs_n = bsc_cs3_n;
    assign O_sdram_ras_n = sdram_ras_n;
    assign O_sdram_cas_n = sdram_cas_n;
    assign O_sdram_wen_n = bsc_rd_wr;
    assign O_sdram_dqm = bsc_we_n;
    assign O_sdram_cke = bsc_cke;
    assign O_sdram_clk = sdram_clk;
endmodule
