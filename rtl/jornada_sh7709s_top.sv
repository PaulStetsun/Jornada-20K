// Jornada SH7709S SoC bring-up top for Sipeed Tang Nano 20K.
//
// Hardware in this milestone:
//   * Native HyperSquid3 SH7709S CPU + BSC
//   * BSC native SDRAM signals, with PLL-phase-shifted SDRAM clock, wired to the Tang Nano 20K
//   * 640x480 HDMI test raster with a centred Jornada 640x240 panel area
//   * RP2040 FPGA Companion HID keyboard -> Jornada keyboard matrix
//   * RP2040 FPGA Companion mouse -> SH7709 ADC touch-panel channels + HDMI cursor
//   * Direct PS/2 keyboard input retained as a second keyboard source
//
// The area-0 read source is the generated SH-3 SDRAM bring-up ROM. It
// configures the BSC, validates selected SDRAM addresses/lanes and parks at
// PASS/FAIL. This is NOT Windows CE and does not boot an OEM Jornada image.
module jornada_sh7709s_top #(
    parameter [31:0] RESET_PC = 32'hA000_0000
) (
    input  wire        clk27M,
    input  wire [1:0]  BTN,

    // Direct PS/2 keyboard port (open-collector lines, pulled up to 3.3V).
    inout  wire        ps2_kb_clk,
    inout  wire        ps2_kb_dat,

    // MiSTle FPGA Companion SPI (RP2040/Pico)
    input  wire        mcu_spi_csn,
    input  wire        mcu_spi_sck,
    input  wire        mcu_spi_mosi,
    output wire        mcu_spi_miso,
    output wire        mcu_spi_irq,

    // HDMI TMDS
    output wire        tmds_clk_n,
    output wire        tmds_clk_p,
    output wire [2:0]  tmds_d_n,
    output wire [2:0]  tmds_d_p,

    // Tang Nano 20K on-board 32-bit SDR SDRAM (Gowin magic ports)
    inout  wire [31:0] IO_sdram_dq,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire        O_sdram_cke,
    output wire        O_sdram_clk,
    output wire [3:0]  O_sdram_dqm,

    output wire [5:0]  LED,

    // Board-level interfaces shared with the author's Next186 design.
    // SD, UART and audio pins are parked safely until their guest-side
    // controllers are integrated; Companion SPI and PS/2 remain active.
    output wire        mmc_ncs,
    output wire        spi_clk,
    input  wire        spi_miso,
    output wire        spi_mosi,
    output wire [1:0]  spi_pup,
    input  wire        usart_rx,
    output wire        usart_tx,
    output wire        sigma_l,
    output wire        sigma_r
);

    // Keep the remaining Next186-compatible board interfaces in defined,
    // electrically inactive states until their SH-3 guest drivers land.
    // In particular, never select the SD card during FPGA reset/bring-up.
    assign mmc_ncs = 1'b1;
    assign spi_clk  = 1'b0;
    assign spi_mosi = 1'b1;
    assign spi_pup  = 2'b11;
    assign usart_tx = 1'b1;
    assign sigma_l  = 1'b0;
    assign sigma_r  = 1'b0;
    wire unused_usart_rx = usart_rx;
    wire unused_spi_miso = spi_miso;

    // ---------------------------------------------------------------------
    // Clocks and power-on reset
    // ---------------------------------------------------------------------
    wire clk_core;
    wire sys_pll_lock;
    wire clk_core_div4, clk_core_div3, clk_core_phase;
    Gowin_rPLL u_core_pll (
        .clkin(clk27M),
        .reset(BTN[1]),
        .clkout(clk_core),
        .lock(sys_pll_lock),
        .clkoutd(clk_core_div4),
        .clkoutd3(clk_core_div3),
        .clkoutp(clk_core_phase)
    );

    wire clk_pixel_5x;
    wire video_pll_lock;
    wire clk_pixel;
    Gowin_rPLL2 u_video_pll (
        .clkin(clk27M),
        .reset(BTN[1]),
        .clkout(clk_pixel_5x),
        .lock(video_pll_lock)
    );
    Gowin_CLKDIV u_video_div (
        .hclkin(clk_pixel_5x),
        .resetn(video_pll_lock),
        .clkout(clk_pixel)
    );

    reg [18:0] por_count = 19'd0;
    reg por_reset = 1'b1;
    always @(posedge clk27M) begin
        if (BTN[1] || !sys_pll_lock || !video_pll_lock) begin
            por_count <= 19'd0;
            por_reset <= 1'b1;
        end else if (por_count != 19'h7ffff) begin
            por_count <= por_count + 1'b1;
            por_reset <= 1'b1;
        end else begin
            por_reset <= 1'b0;
        end
    end
    wire reset = por_reset;

    // The board has no dedicated 32.768 kHz crystal. This divided reference
    // is a close RTC clock substitute (~32.767 kHz); timekeeping accuracy is
    // not intended to be battery-clock accurate in the bring-up build.
    reg [8:0] rtc_div = 9'd0;
    reg rtc_clk = 1'b0;
    always @(posedge clk27M) begin
        if (reset) begin
            rtc_div <= 9'd0;
            rtc_clk <= 1'b0;
        end else if (rtc_div == 9'd411) begin
            rtc_div <= 9'd0;
            rtc_clk <= ~rtc_clk;
        end else begin
            rtc_div <= rtc_div + 1'b1;
        end
    end

    // ---------------------------------------------------------------------
    // SH7709S external bus and native SDRAM connection
    // ---------------------------------------------------------------------
    wire [25:0] bsc_a;
    wire [31:0] bsc_d_o;
    wire        bsc_d_oe;
    wire [31:0] sdram_d_i;
    wire [31:0] bsc_d_i;

    wire bsc_bs_n;
    wire bsc_cs0_n, bsc_cs2_n, bsc_cs3_n;
    wire bsc_cs4_n, bsc_cs5_n, bsc_cs6_n;
    wire bsc_rd_wr, bsc_ras3l_n, bsc_ras3u_n;
    wire bsc_casl_n, bsc_casu_n;
    wire [3:0] bsc_we_n;
    wire bsc_rd_n, bsc_cke, bsc_ckio;
    wire bsc_back_n, bsc_bus_oe, bsc_rascas_oe;
    wire bsc_a_pu, bsc_d_pu, bsc_irqout_n;
    wire bsc_ckio_pcen, bsc_ckio_ncen;

    // The Area-0 ROM validates SDRAM, then hands off at 0x7F0 to the
    // CE second-stage loader at 0x800. A failure in either stage parks at
    // the fixed 0x7F8 marker. LED0 therefore means SDRAM validation passed,
    // not that Windows CE has completed its boot.
    wire bootrom_read = !bsc_cs0_n && !bsc_rd_n && !bsc_d_oe;
    wire [31:0] bootrom_data;
    jornada_boot_rom u_boot_rom (
        .address(bsc_a),
        .data(bootrom_data)
    );
    assign bsc_d_i = bootrom_read ? bootrom_data : sdram_d_i;

    reg boot_pass_seen = 1'b0;
    reg boot_fail_seen = 1'b0;
    always @(posedge clk_core) begin
        if (reset) begin
            boot_pass_seen <= 1'b0;
            boot_fail_seen <= 1'b0;
        end else if (bootrom_read) begin
            if (bsc_a[10:2] == 9'h1FC) boot_pass_seen <= 1'b1; // SDRAM validation handoff
            if (bsc_a[10:2] == 9'h1FE) boot_fail_seen <= 1'b1;
        end
    end

    // Sample BSC CKIO one quarter of its period later using the PLL's
    // 180-degree phase output. This gives the SiP SDRAM a real setup window.
    jornada_sh7709s_sdram_clock u_sdram_clock (
        .i_CLK_PHASE(clk_core_phase),
        .i_RESET(reset),
        .i_CKIO(bsc_ckio),
        .o_SDRAM_CLK(sdram_clk)
    );

    jornada_sh7709s_sdram_pins u_sdram_pins (
        .bsc_a(bsc_a),
        .bsc_d_o(bsc_d_o),
        .bsc_d_oe(bsc_d_oe),
        .bsc_d_i(sdram_d_i),
        .bsc_cs3_n(bsc_cs3_n),
        .bsc_ras3l_n(bsc_ras3l_n),
        .bsc_ras3u_n(bsc_ras3u_n),
        .bsc_casl_n(bsc_casl_n),
        .bsc_casu_n(bsc_casu_n),
        .bsc_rd_wr(bsc_rd_wr),
        .bsc_we_n(bsc_we_n),
        .bsc_cke(bsc_cke),
        .sdram_clk(sdram_clk),
        .IO_sdram_dq(IO_sdram_dq),
        .O_sdram_addr(O_sdram_addr),
        .O_sdram_ba(O_sdram_ba),
        .O_sdram_cs_n(O_sdram_cs_n),
        .O_sdram_ras_n(O_sdram_ras_n),
        .O_sdram_cas_n(O_sdram_cas_n),
        .O_sdram_wen_n(O_sdram_wen_n),
        .O_sdram_cke(O_sdram_cke),
        .O_sdram_clk(O_sdram_clk),
        .O_sdram_dqm(O_sdram_dqm)
    );

    // Generic memory transaction-port signals are observed for debug here.
    // The native SDRAM area uses the BSC pin engine above. Area-0 reads are
    // served by the NOP stub until the firmware loader is added.
    wire mem_req, mem_wr, mem_burst, mem_ereq, mem_ewr, mem_pend, mem_pwr;
    wire [1:0] mem_size;
    wire [28:0] mem_addr, mem_eaddr, mem_paddr;
    wire [4:0] mem_len;
    wire mem_saddr;
    wire [6:0] mem_cs_n;
    wire [3:0] mem_wstrb;
    wire mem_de, mem_rsp_ready;
    wire [31:0] mem_wdata;

    // Jornada keyboard input: both direct PS/2 and Companion HID close
    // contacts in the same original 8x16 matrix sensed on PTC/PTF.
    wire [7:0] ptd_o, ptd_oe, pte_o, pte_oe;
    wire [7:0] ptc_keyboard_i, ptf_keyboard_i;
    wire [7:0] ptc_ps2_i, ptf_ps2_i;
    wire [7:0] ptc_hid_i, ptf_hid_i;
    wire keyboard_activity, keyboard_frame_error;
    wire companion_keyboard_activity;

    // Companion SPI is clocked in the SH7709 domain so key transitions,
    // matrix scanning and touch ADC state do not cross clock domains.
    wire spi_sys_strobe, spi_hid_strobe, spi_osd_strobe, spi_sdc_strobe;
    wire spi_start;
    wire [7:0] spi_sys_din, spi_hid_din, spi_osd_din, spi_sdc_din;
    wire [7:0] spi_dout;
    wire sdc_irq_n;
    wire spi_activity;

    // Logical Jornada panel coordinates and SH7709 ADC equivalents.
    wire [9:0] pen_x, pen_x_video;
    wire [7:0] pen_y, pen_y_video;
    wire pen_down, pen_down_video;
    wire [10:0] pen_x_ext = {1'b0, pen_x};
    wire [10:0] pen_y_ext = {3'b000, pen_y};
    // HP 6xx touch calibration: X=38..950, Y=80..900.
    // Shift/add ratios approximate the exact panel endpoint mapping without
    // a run-time divider in the FPGA datapath.
    wire [10:0] adc_x_scaled = pen_x_ext + (pen_x_ext >> 2) +
                               (pen_x_ext >> 3) + (pen_x_ext >> 5) +
                               (pen_x_ext >> 6) + (pen_x_ext >> 8) +
                               (pen_x_ext >> 10) + (pen_x_ext >> 11);
    wire [10:0] adc_y_scaled = (pen_y_ext << 1) + pen_y_ext +
                               (pen_y_ext >> 2) + (pen_y_ext >> 3) +
                               (pen_y_ext >> 4) - (pen_y_ext >> 8) -
                               (pen_y_ext >> 9) - (pen_y_ext >> 11);
    wire [9:0] adc_channel1 = 10'd80 + adc_y_scaled[9:0]; // Y
    wire [9:0] adc_channel2 = 10'd38 + adc_x_scaled[9:0]; // X
    wire [7:0] pth_inputs = {4'hF, pen_down, 3'h7}; // PTH3 = pen-down input

    jornada_ps2_keyboard u_keyboard_ps2 (
        .clk(clk_core),
        .reset(reset),
        .ps2_clk(ps2_kb_clk),
        .ps2_data(ps2_kb_dat),
        .ptd_o(ptd_o),
        .ptd_oe(ptd_oe),
        .pte_o(pte_o),
        .pte_oe(pte_oe),
        .ptc_i(ptc_ps2_i),
        .ptf_i(ptf_ps2_i),
        .key_activity(keyboard_activity),
        .frame_error(keyboard_frame_error)
    );

    jornada_companion_keyboard u_keyboard_companion (
        .clk(clk_core),
        .reset(reset),
        .data_strobe(spi_hid_strobe),
        .data_start(spi_start),
        .data_in(spi_dout),
        .ptd_o(ptd_o),
        .ptd_oe(ptd_oe),
        .pte_o(pte_o),
        .pte_oe(pte_oe),
        .ptc_i(ptc_hid_i),
        .ptf_i(ptf_hid_i),
        .key_activity(companion_keyboard_activity)
    );

    // Both keyboard sources are active-low row drivers.
    assign ptc_keyboard_i = ptc_ps2_i & ptc_hid_i;
    assign ptf_keyboard_i = ptf_ps2_i & ptf_hid_i;

    HS3 #(
        .RESET_PC(RESET_PC),
        .BIG_ENDIAN(1'b1),
        .DISABLE_CEN(1'b1),
        .MMU_ENABLE(1'b1)
    ) u_sh7709s (
        .i_POR_n(!reset),
        .i_RST_n(!reset),
        .i_CLK(clk_core),
        .i_CEN(1'b1),
        .o_CKIO(bsc_ckio),
        .o_CKIO_PCEN(bsc_ckio_pcen),
        .o_CKIO_NCEN(bsc_ckio_ncen),
        .i_EXTAL2(rtc_clk),
        .i_ADC_CHANNEL1(adc_channel1),
        .i_ADC_CHANNEL2(adc_channel2),
        .i_COMPANION_SDC_CSN(mcu_spi_csn),
        .i_COMPANION_SDC_STROBE(spi_sdc_strobe),
        .i_COMPANION_SDC_START(spi_start),
        .i_COMPANION_SDC_DATA(spi_dout),
        .o_COMPANION_SDC_DATA(spi_sdc_din),
        .o_COMPANION_SDC_IRQ_N(sdc_irq_n),

        .o_A(bsc_a),
        .o_D_O(bsc_d_o),
        .o_D_OE(bsc_d_oe),
        .i_D_I(bsc_d_i),
        .o_BS_n(bsc_bs_n),
        .o_CS0_n(bsc_cs0_n),
        .o_CS2_n(bsc_cs2_n),
        .o_CS3_n(bsc_cs3_n),
        .o_CS4_n(bsc_cs4_n),
        .o_CS5_n(bsc_cs5_n),
        .o_CS6_n(bsc_cs6_n),
        .o_RD_WR(bsc_rd_wr),
        .o_RAS3L_n(bsc_ras3l_n),
        .o_RAS3U_n(bsc_ras3u_n),
        .o_CASL_n(bsc_casl_n),
        .o_CASU_n(bsc_casu_n),
        .o_WE_n(bsc_we_n),
        .o_RD_n(bsc_rd_n),
        .i_WAIT_n(1'b1),
        .i_MD4(1'b1),
        .i_MD3(1'b1),
        .o_CKE(bsc_cke),
        .i_BREQ_n(1'b1),
        .o_BACK_n(bsc_back_n),
        .o_BUS_OE(bsc_bus_oe),
        .o_RASCAS_OE(bsc_rascas_oe),
        .o_A_PU(bsc_a_pu),
        .o_D_PU(bsc_d_pu),
        .o_IRQOUT_n(bsc_irqout_n),

        .o_MEM_REQ(mem_req),
        .o_MEM_WR(mem_wr),
        .o_MEM_BURST(mem_burst),
        .o_MEM_SIZE(mem_size),
        .o_MEM_ADDR(mem_addr),
        .o_MEM_EREQ(mem_ereq),
        .o_MEM_EADDR(mem_eaddr),
        .o_MEM_EWR(mem_ewr),
        .o_MEM_PEND(mem_pend),
        .o_MEM_PADDR(mem_paddr),
        .o_MEM_PWR(mem_pwr),
        .o_MEM_LEN(mem_len),
        .o_MEM_SADDR(mem_saddr),
        .o_MEM_CS_n(mem_cs_n),
        .o_MEM_WSTRB(mem_wstrb),
        .o_MEM_DE(mem_de),
        .o_MEM_WDATA(mem_wdata),
        .i_MEM_READY(1'b0),
        .i_MEM_RSP_VALID(1'b0),
        .i_MEM_FAULT(1'b0),
        .o_MEM_RSP_READY(mem_rsp_ready),
        .i_MEM_HOLD(1'b0),

        .i_NMI(1'b0),

        .i_PTA_I(8'hFF),
        .o_PTA_O(), .o_PTA_OE(), .o_PTA_PU(),
        .i_PTB_I(8'hFF),
        .o_PTB_O(), .o_PTB_OE(), .o_PTB_PU(),
        .i_PTC_I(ptc_keyboard_i),
        .o_PTC_O(), .o_PTC_OE(), .o_PTC_PU(),
        .i_PTD_I(8'hFF),
        .o_PTD_O(ptd_o), .o_PTD_OE(ptd_oe), .o_PTD_PU(),
        .i_PTE_I(8'hFF),
        .o_PTE_O(pte_o), .o_PTE_OE(pte_oe), .o_PTE_PU(),
        .i_PTF_I(ptf_keyboard_i),
        .o_PTF_PU(),
        .i_PTG_I(8'hFF),
        .o_PTG_PU(),
        .i_PTH_I(pth_inputs),
        .o_PTH_O(), .o_PTH_OE(), .o_PTH_PU(),
        .i_PTJ_I(8'hFF),
        .o_PTJ_O(), .o_PTJ_OE(), .o_PTJ_PU(),
        .i_PTK_I(8'hFF),
        .o_PTK_O(), .o_PTK_OE(), .o_PTK_PU(),
        .i_PTL_I(8'hFF),
        .i_SCPT_I(8'hFF),
        .o_SCPT_O(), .o_SCPT_OE(), .o_SCPT_PU()
    );

    // ---------------------------------------------------------------------
    // Companion mouse -> Jornada pen input
    // ---------------------------------------------------------------------
    assign spi_sys_din = 8'h00;
    assign spi_osd_din = 8'h00;
    assign spi_hid_din = 8'h00;

    mcu_spi u_companion_spi (
        .clk(clk_core),
        .reset(reset),
        .spi_io_ss(mcu_spi_csn),
        .spi_io_clk(mcu_spi_sck),
        .spi_io_din(mcu_spi_mosi),
        .spi_io_dout(mcu_spi_miso),
        .mcu_sys_strobe(spi_sys_strobe),
        .mcu_hid_strobe(spi_hid_strobe),
        .mcu_osd_strobe(spi_osd_strobe),
        .mcu_sdc_strobe(spi_sdc_strobe),
        .mcu_start(spi_start),
        .mcu_sys_din(spi_sys_din),
        .mcu_hid_din(spi_hid_din),
        .mcu_osd_din(spi_osd_din),
        .mcu_sdc_din(spi_sdc_din),
        .mcu_dout(spi_dout),
        .spi_activity(spi_activity)
    );
    assign mcu_spi_irq = sdc_irq_n;

    wire mouse_event;
    wire [2:0] mouse_buttons;
    wire signed [8:0] mouse_dx, mouse_dy;
    jornada_companion_mouse u_mouse_packet (
        .clk(clk_core),
        .reset(reset),
        .data_strobe(spi_hid_strobe),
        .data_start(spi_start),
        .data_in(spi_dout),
        .event_strobe(mouse_event),
        .buttons(mouse_buttons),
        .dx(mouse_dx),
        .dy(mouse_dy)
    );

    jornada_mouse_touch u_touch (
        .clk(clk_core),
        .reset(reset),
        .event_strobe(mouse_event),
        .buttons(mouse_buttons),
        .dx(mouse_dx),
        .dy(mouse_dy),
        .pen_x(pen_x),
        .pen_y(pen_y),
        .pen_down(pen_down)
    );

    // Transfer the stable pen coordinate pair into the HDMI pixel domain.
    // Delay the event one source clock so touch coordinates have updated.
    reg pen_update_q;
    always @(posedge clk_core or posedge reset) begin
        if (reset) pen_update_q <= 1'b0;
        else pen_update_q <= mouse_event;
    end

    jornada_pen_video_cdc u_pen_video_cdc (
        .clk_source(clk_core),
        .clk_video(clk_pixel),
        .reset(reset),
        .source_update(pen_update_q),
        .source_x(pen_x),
        .source_y(pen_y),
        .source_down(pen_down),
        .video_x(pen_x_video),
        .video_y(pen_y_video),
        .video_down(pen_down_video)
    );

    // ---------------------------------------------------------------------
    // HDMI panel test image (OS display engine comes in a later milestone)
    // ---------------------------------------------------------------------
    wire [9:0] x, y;
    wire active, hsync, vsync, panel_active;
    wire [9:0] panel_x;
    wire [8:0] panel_y;
    jornada_vga_timing u_timing (
        .clk_pixel(clk_pixel),
        .reset(reset),
        .x(x), .y(y),
        .active(active), .hsync(hsync), .vsync(vsync),
        .panel_active(panel_active),
        .panel_x(panel_x), .panel_y(panel_y)
    );

    wire [7:0] red, green, blue;
    jornada_test_pattern u_pattern (
        .x(x), .y(y[8:0]), .active(active), .panel_active(panel_active),
        .pen_x(pen_x_video), .pen_y(pen_y_video),
        .red(red), .green(green), .blue(blue)
    );

    reg [7:0] red_q, green_q, blue_q;
    reg hs_q, vs_q, de_q;
    always @(posedge clk_pixel) begin
        red_q <= red;
        green_q <= green;
        blue_q <= blue;
        hs_q <= hsync;
        vs_q <= vsync;
        de_q <= active;
    end

    reg [3:0] hdmi_reset_sync = 4'b0000;
    always @(posedge clk_pixel or posedge reset) begin
        if (reset) hdmi_reset_sync <= 4'b0000;
        else hdmi_reset_sync <= {hdmi_reset_sync[2:0], 1'b1};
    end
    wire hdmi_resetn = hdmi_reset_sync[3];

    reg [1:0] serdes_reset_sync = 2'b11;
    always @(posedge clk_pixel_5x or negedge hdmi_resetn) begin
        if (!hdmi_resetn) serdes_reset_sync <= 2'b11;
        else serdes_reset_sync <= {serdes_reset_sync[0], 1'b0};
    end
    wire serdes_reset = serdes_reset_sync[1];

    wire [9:0] tmds_r, tmds_g, tmds_b;
    svo_tmds enc_b (
        .clk(clk_pixel), .resetn(hdmi_resetn), .de(de_q),
        .ctrl({vs_q,hs_q}), .din(blue_q), .dout(tmds_b)
    );
    svo_tmds enc_g (
        .clk(clk_pixel), .resetn(hdmi_resetn), .de(de_q),
        .ctrl(2'b00), .din(green_q), .dout(tmds_g)
    );
    svo_tmds enc_r (
        .clk(clk_pixel), .resetn(hdmi_resetn), .de(de_q),
        .ctrl(2'b00), .din(red_q), .dout(tmds_r)
    );

    wire [2:0] tmds_serial;
    OSER10 hdmi_serdes0 (
        .Q(tmds_serial[0]),
        .D0(tmds_b[0]), .D1(tmds_b[1]), .D2(tmds_b[2]),
        .D3(tmds_b[3]), .D4(tmds_b[4]), .D5(tmds_b[5]),
        .D6(tmds_b[6]), .D7(tmds_b[7]), .D8(tmds_b[8]),
        .D9(tmds_b[9]),
        .PCLK(clk_pixel), .FCLK(clk_pixel_5x), .RESET(serdes_reset)
    );
    OSER10 hdmi_serdes1 (
        .Q(tmds_serial[1]),
        .D0(tmds_g[0]), .D1(tmds_g[1]), .D2(tmds_g[2]),
        .D3(tmds_g[3]), .D4(tmds_g[4]), .D5(tmds_g[5]),
        .D6(tmds_g[6]), .D7(tmds_g[7]), .D8(tmds_g[8]),
        .D9(tmds_g[9]),
        .PCLK(clk_pixel), .FCLK(clk_pixel_5x), .RESET(serdes_reset)
    );
    OSER10 hdmi_serdes2 (
        .Q(tmds_serial[2]),
        .D0(tmds_r[0]), .D1(tmds_r[1]), .D2(tmds_r[2]),
        .D3(tmds_r[3]), .D4(tmds_r[4]), .D5(tmds_r[5]),
        .D6(tmds_r[6]), .D7(tmds_r[7]), .D8(tmds_r[8]),
        .D9(tmds_r[9]),
        .PCLK(clk_pixel), .FCLK(clk_pixel_5x), .RESET(serdes_reset)
    );

    ELVDS_OBUF hdmi_buf_clk (.I(clk_pixel), .O(tmds_clk_p), .OB(tmds_clk_n));
    ELVDS_OBUF hdmi_buf0 (.I(tmds_serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    ELVDS_OBUF hdmi_buf1 (.I(tmds_serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    ELVDS_OBUF hdmi_buf2 (.I(tmds_serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));

    // Tang Nano 20K LEDs are active-low.
    // Active-low board LEDs: PASS and FAIL are sticky until reset.
    assign LED[0] = ~boot_pass_seen;
    assign LED[1] = ~boot_fail_seen;
    assign LED[2] = bsc_cs3_n;
    assign LED[3] = bsc_ras3l_n;
    assign LED[4] = ~(spi_activity | keyboard_activity | keyboard_frame_error |
                      companion_keyboard_activity);
    assign LED[5] = ~pen_down;

endmodule
