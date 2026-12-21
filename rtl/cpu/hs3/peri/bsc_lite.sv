`default_nettype wire

// Lightweight SH7709S Bus State Controller & P-bus bridge for Tang Nano 20K.
// Replaces HS3's full 2,482-line external-pin BSC + DMAC to save ~4,000+ LUTs
// while keeping full SH7709S peripheral decode (TMU, RTC, IOPORT, BSC regs)
// and exporting a clean 32-bit external SoC bus for SDRAM, Boot ROM, HD64461,
// ADC, UART, and MicroSD SPI.
module bsc_lite #(
    parameter BIG_ENDIAN = 1'b0
) (
    input  wire        i_POR_n,
    input  wire        i_RST_n,
    input  wire        i_CLK,
    input  wire        i_CEN,

    IBus_1.slave       I_BUS,
    IBus_2.master      REG_TMU,
    IBus_2.master      REG_RTC,
    IBus_2.master      REG_PORT,

    // Clean external SoC bus (Area 0..6 + Area-1 extended peripherals like ADC/SCIF)
    output reg         o_EXT_REQ,
    output reg         o_EXT_WR,
    output reg  [1:0]  o_EXT_SIZE,
    output reg  [28:0] o_EXT_ADDR,
    output reg  [31:0] o_EXT_WDATA,
    output reg  [3:0]  o_EXT_WSTRB,
    input  wire        i_EXT_ACK,
    input  wire [31:0] i_EXT_RDATA
);

    wire [31:0] fa      = I_BUS.req_addr;
    wire        fe_p4   = (fa[31:29] == 3'b111);
    wire [2:0]  fe_area = fa[28:26];

    // SH7709S on-chip register windows
    wire fe_bsc_reg = (fa[31:8] == 24'hFFFF_FF) &&
                      (fa[7:4] == 4'h5 || fa[7:4] == 4'h6 || fa[7:4] == 4'h7);
    wire fe_sdmr    = (fa[31:12] == 20'hFFFFD) || (fa[31:12] == 20'hFFFFE);
    wire fe_tmu     = (fa[31:8] == 24'hFFFF_FE) &&
                      (fa[7:4] == 4'h9 || fa[7:4] == 4'hA || fa[7:4] == 4'hB);
    wire fe_rtc     = (fa[31:8] == 24'hFFFF_FE) &&
                      (fa[7:4] == 4'hC || fa[7:4] == 4'hD);
    wire fe_port    = !fe_p4 && (fe_area == 3'd1) && (fa[25:6] == 20'h0_0004);
    wire fe_pbus    = fe_tmu || fe_rtc || fe_port;

    // Area 1 extended SH7709 peripherals (SCIF 0x04000150, ADC 0x04000180, etc.)
    // are forwarded to external SoC fabric so top-level can serve them cleanly.
    wire fe_ext_a1  = !fe_p4 && (fe_area == 3'd1) && (fa[25:8] == 18'h0_0001) && !fe_port;
    wire fe_local   = fe_bsc_reg || fe_sdmr ||
                      (fe_p4 && !fe_tmu && !fe_rtc) ||
                      (!fe_p4 && ((fe_area == 3'd1 && !fe_port && !fe_ext_a1) || fe_area == 3'd7));

    // Minimal BSC configuration registers (read/write shadow so boot code/OAL works)
    reg [15:0] reg_bcr1, reg_bcr2, reg_wcr1, reg_wcr2, reg_mcr;
    reg [7:0]  reg_rtcsr, reg_rtcnt, reg_rtcor;

    // Right-justify write data from byte strobes for IBus_2 & BSC regs
    reg [31:0] wdata_rj;
    always @* begin
        case (I_BUS.req_wstrb)
            4'b1000: wdata_rj = {24'd0, I_BUS.req_wdata[31:24]};
            4'b0100: wdata_rj = {24'd0, I_BUS.req_wdata[23:16]};
            4'b0010: wdata_rj = {24'd0, I_BUS.req_wdata[15:8]};
            4'b0001: wdata_rj = {24'd0, I_BUS.req_wdata[7:0]};
            4'b1100: wdata_rj = {16'd0, I_BUS.req_wdata[31:16]};
            4'b0011: wdata_rj = {16'd0, I_BUS.req_wdata[15:0]};
            default: wdata_rj = I_BUS.req_wdata;
        endcase
    end

    localparam [2:0]
        ST_IDLE    = 3'd0,
        ST_PBS_ACC = 3'd1,
        ST_EXT_WT  = 3'd2,
        ST_RSP     = 3'd3;

    reg [2:0]  state;
    reg [1:0]  pbs_win_q; // 0=TMU, 1=RTC, 2=PORT
    reg [7:0]  pbs_addr_q;
    reg        pbs_we_q;
    reg [1:0]  pbs_size_q;
    reg [31:0] pbs_wdata_q;
    reg [31:0] rsp_data_q;

    wire [31:0] pbs_sel_rdata = (pbs_win_q == 2'd0) ? REG_TMU.rdata :
                                (pbs_win_q == 2'd1) ? REG_RTC.rdata :
                                                      REG_PORT.rdata;

    reg [31:0] pbs_rdata_rep;
    always @* begin
        case (pbs_size_q)
            2'd0:    pbs_rdata_rep = {4{pbs_sel_rdata[7:0]}};
            2'd1:    pbs_rdata_rep = {2{pbs_sel_rdata[15:0]}};
            default: pbs_rdata_rep = pbs_sel_rdata;
        endcase
    end

    reg [15:0] bsc_rdata_16;
    always @* begin
        case (fa[7:0])
            8'h60:   bsc_rdata_16 = reg_bcr1;
            8'h62:   bsc_rdata_16 = reg_bcr2;
            8'h64:   bsc_rdata_16 = reg_wcr1;
            8'h66:   bsc_rdata_16 = reg_wcr2;
            8'h68:   bsc_rdata_16 = reg_mcr;
            8'h6E:   bsc_rdata_16 = {8'h00, reg_rtcsr};
            8'h70:   bsc_rdata_16 = {8'h00, reg_rtcnt};
            8'h72:   bsc_rdata_16 = {8'h00, reg_rtcor};
            default: bsc_rdata_16 = 16'h0000;
        endcase
    end

    assign I_BUS.req_ready = (state == ST_IDLE);
    assign I_BUS.rsp_valid = (state == ST_RSP);
    assign I_BUS.rsp_rdata = rsp_data_q;
    assign I_BUS.rsp_fault = 1'b0;

    assign REG_TMU.stb    = (state == ST_PBS_ACC) && (pbs_win_q == 2'd0);
    assign REG_RTC.stb    = (state == ST_PBS_ACC) && (pbs_win_q == 2'd1);
    assign REG_PORT.stb   = (state == ST_PBS_ACC) && (pbs_win_q == 2'd2);

    assign REG_TMU.we     = pbs_we_q;
    assign REG_TMU.size   = pbs_size_q;
    assign REG_TMU.addr   = pbs_addr_q;
    assign REG_TMU.wdata  = pbs_wdata_q;

    assign REG_RTC.we     = pbs_we_q;
    assign REG_RTC.size   = pbs_size_q;
    assign REG_RTC.addr   = pbs_addr_q;
    assign REG_RTC.wdata  = pbs_wdata_q;

    assign REG_PORT.we    = pbs_we_q;
    assign REG_PORT.size  = pbs_size_q;
    assign REG_PORT.addr  = pbs_addr_q;
    assign REG_PORT.wdata = pbs_wdata_q;

    always @(posedge i_CLK or negedge i_POR_n) begin
        if (!i_POR_n) begin
            reg_bcr1  <= 16'h0000;
            reg_bcr2  <= 16'h3FF0;
            reg_wcr1  <= 16'h3FF3;
            reg_wcr2  <= 16'hFFFF;
            reg_mcr   <= 16'h0000;
            reg_rtcsr <= 8'h00;
            reg_rtcnt <= 8'h00;
            reg_rtcor <= 8'h00;
        end else if (i_CEN && (state == ST_IDLE) && I_BUS.req_valid && I_BUS.req_write && fe_bsc_reg) begin
            case (fa[7:0])
                8'h60: reg_bcr1  <= wdata_rj[15:0];
                8'h62: reg_bcr2  <= wdata_rj[15:0];
                8'h64: reg_wcr1  <= wdata_rj[15:0];
                8'h66: reg_wcr2  <= wdata_rj[15:0];
                8'h68: reg_mcr   <= wdata_rj[15:0];
                8'h6E: if (wdata_rj[15:8] == 8'hA5) reg_rtcsr <= wdata_rj[7:0];
                8'h70: if (wdata_rj[15:8] == 8'hA5) reg_rtcnt <= wdata_rj[7:0];
                8'h72: if (wdata_rj[15:8] == 8'hA5) reg_rtcor <= wdata_rj[7:0];
                default: ;
            endcase
        end
    end

    always @(posedge i_CLK or negedge i_RST_n) begin
        if (!i_RST_n) begin
            state       <= ST_IDLE;
            pbs_win_q   <= 2'd0;
            pbs_addr_q  <= 8'd0;
            pbs_we_q    <= 1'b0;
            pbs_size_q  <= 2'd0;
            pbs_wdata_q <= 32'd0;
            rsp_data_q  <= 32'd0;
            o_EXT_REQ   <= 1'b0;
            o_EXT_WR    <= 1'b0;
            o_EXT_SIZE  <= 2'd0;
            o_EXT_ADDR  <= 29'd0;
            o_EXT_WDATA <= 32'd0;
            o_EXT_WSTRB <= 4'd0;
        end else if (i_CEN) begin
            case (state)
                ST_IDLE: begin
                    o_EXT_REQ <= 1'b0;
                    if (I_BUS.req_valid) begin
                        if (fe_pbus) begin
                            pbs_win_q   <= fe_tmu ? 2'd0 : fe_rtc ? 2'd1 : 2'd2;
                            pbs_addr_q  <= fa[7:0];
                            pbs_we_q    <= I_BUS.req_write;
                            pbs_size_q  <= I_BUS.req_size;
                            pbs_wdata_q <= wdata_rj;
                            state       <= ST_PBS_ACC;
                        end else if (fe_local) begin
                            rsp_data_q  <= fe_bsc_reg ? {2{bsc_rdata_16}} : 32'h0000_0000;
                            state       <= ST_RSP;
                        end else begin
                            o_EXT_REQ   <= 1'b1;
                            o_EXT_WR    <= I_BUS.req_write;
                            o_EXT_SIZE  <= I_BUS.req_size;
                            o_EXT_ADDR  <= fa[28:0];
                            o_EXT_WDATA <= I_BUS.req_wdata;
                            o_EXT_WSTRB <= I_BUS.req_wstrb;
                            state       <= ST_EXT_WT;
                        end
                    end
                end

                ST_PBS_ACC: begin
                    rsp_data_q <= pbs_rdata_rep;
                    state      <= ST_RSP;
                end

                ST_EXT_WT: begin
                    if (i_EXT_ACK) begin
                        o_EXT_REQ  <= 1'b0;
                        rsp_data_q <= i_EXT_RDATA;
                        state      <= ST_RSP;
                    end
                end

                ST_RSP: begin
                    if (I_BUS.rsp_ready)
                        state <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
