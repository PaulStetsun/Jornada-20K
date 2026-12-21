`default_nettype wire

// Jornada-20K: Native SH7709S (SH-3 Little-Endian) + BSRAM MMU + HD64461 +
// 8 MiB SDR SDRAM + 640x240 HDMI Framebuffer + MicroSD FAT16 Loader +
// RP2040 FPGA Companion USB Keyboard/Mouse for Sipeed Tang Nano 20K.
module jornada_sh7709s_top #(
    parameter [31:0] RESET_PC = 32'hA000_0000
) (
    input  wire        clk27M,
    input  wire [1:0]  BTN,          // BTN[1]=S2 Reset, BTN[0]=S1 Scale 1x/2x toggle

    // Direct PS/2 keyboard fallback (open-collector, 3.3V pull-up)
    inout  wire        ps2_kb_clk,
    inout  wire        ps2_kb_dat,

    // MiSTle FPGA Companion SPI (RP2040/Pico: USB Keyboard + USB Mouse)
    input  wire        mcu_spi_csn,
    input  wire        mcu_spi_sck,
    input  wire        mcu_spi_mosi,
    output wire        mcu_spi_miso,
    output wire        mcu_spi_irq,

    // Onboard MicroSD Card Slot (SPI mode, same pinout as Next186-Tang-Nano-20K)
    output wire        mmc_ncs,
    output wire        spi_clk,
    input  wire        spi_miso,
    output wire        spi_mosi,
    output wire [1:0]  spi_pup,

    // UART (115200 8N1 debug/console, HD64461 UART at 0xB0008000)
    output wire        usart_tx,
    input  wire        usart_rx,

    // HDMI TMDS (640x480@60 carrying 640x240 Jornada LCD framebuffer)
    output wire        tmds_clk_n,
    output wire        tmds_clk_p,
    output wire [2:0]  tmds_d_n,
    output wire [2:0]  tmds_d_p,

    // Tang Nano 20K internal 32-bit SDR SDRAM (Gowin magic ports)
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

    output wire [5:0]  LED
);

    // -------------------------------------------------------------------------
    // Clocks and Power-On Reset
    // -------------------------------------------------------------------------
    wire clk_sdram;        // 64.8 MHz
    wire clk_sdram_phase;  // 64.8 MHz 180-deg phase for O_sdram_clk
    wire clk_cpu_div4;     // 16.2 MHz (unused)
    wire clk_cpu_div3_un;  // 21.6 MHz (unused)
    wire sys_pll_lock;

    Gowin_rPLL u_core_pll (
        .clkin   (clk27M),
        .reset   (BTN[1]),
        .clkout  (clk_sdram),
        .lock    (sys_pll_lock),
        .clkoutd (clk_cpu_div4),
        .clkoutd3(clk_cpu_div3_un),
        .clkoutp (clk_sdram_phase)
    );

    wire clk_pixel_5x;     // 371.25 MHz
    wire clk_cpu_5x;       // 123.75 MHz (CLKOUTD3 = 371.25 / 3)
    wire video_pll_lock;
    wire clk_pixel;        // 74.25 MHz (371.25 / 5)
    wire clk_cpu;          // 24.75 MHz (123.75 / 5, independent of 64.8 MHz SDRAM!)
    Gowin_rPLL2 u_video_pll (
        .clkin   (clk27M),
        .reset   (BTN[1]),
        .clkout  (clk_pixel_5x),
        .clkoutd3(clk_cpu_5x),
        .lock    (video_pll_lock)
    );
    Gowin_CLKDIV u_video_div (
        .hclkin (clk_pixel_5x),
        .resetn (video_pll_lock),
        .clkout (clk_pixel)
    );
    Gowin_CLKDIV u_cpu_div (
        .hclkin (clk_cpu_5x),
        .resetn (video_pll_lock),
        .clkout (clk_cpu)
    );

    reg [18:0] por_count = 19'd0;
    reg        por_reset = 1'b1;
    always @(posedge clk27M) begin
        if (BTN[1] || !sys_pll_lock || !video_pll_lock) begin
            por_count <= 19'd0;
            por_reset <= 1'b1;
        end else if (por_count != 19'h7ffff) begin
            por_count <= por_count + 19'd1;
            por_reset <= 1'b1;
        end else begin
            por_reset <= 1'b0;
        end
    end
    wire reset  = por_reset;
    wire resetn = ~por_reset;

    // ~32.768 kHz RTC clock substitute from 27 MHz
    reg [8:0] rtc_div = 9'd0;
    reg       rtc_clk = 1'b0;
    always @(posedge clk27M) begin
        if (reset) begin
            rtc_div <= 9'd0;
            rtc_clk <= 1'b0;
        end else if (rtc_div == 9'd411) begin
            rtc_div <= 9'd0;
            rtc_clk <= ~rtc_clk;
        end else begin
            rtc_div <= rtc_div + 9'd1;
        end
    end

    // BTN[0] (S1) debounced toggle between 1:1 centred 640x240 and 2x vertical 640x480
    reg [19:0] btn0_cnt = 20'd0;
    reg        btn0_prev = 1'b0;
    reg        scale_2x_btn = 1'b0;
    always @(posedge clk_pixel) begin
        if (reset) begin
            btn0_cnt     <= 20'd0;
            btn0_prev    <= 1'b0;
            scale_2x_btn <= 1'b0;
        end else if (btn0_cnt != 20'd0) begin
            btn0_cnt <= btn0_cnt - 20'd1;
        end else begin
            btn0_prev <= BTN[0];
            if (BTN[0] && !btn0_prev) begin
                scale_2x_btn <= ~scale_2x_btn;
                btn0_cnt     <= 20'd500000;
            end
        end
    end

    // -------------------------------------------------------------------------
    // SH7709S CPU (HS3_lite, Little-Endian, BSRAM 128-entry MMU enabled)
    // -------------------------------------------------------------------------
    wire        ext_req, ext_wr;
    wire [1:0]  ext_size;
    wire [28:0] ext_addr;
    wire [31:0] ext_wdata;
    wire [3:0]  ext_wstrb;
    wire        ext_ack;
    wire [31:0] ext_rdata;

    wire [7:0]  ptd_o, ptd_oe, pte_o, pte_oe;
    wire [7:0]  ptc_ps2_i, ptf_ps2_i;
    wire [7:0]  ptc_usb_i, ptf_usb_i;
    wire [7:0]  ptc_merged_i = ptc_ps2_i & ptc_usb_i;
    wire [7:0]  ptf_merged_i = ptf_ps2_i & ptf_usb_i;

    wire        hd64461_irq_n;
    wire        adc_irq;
    wire        pen_down;
    wire [9:0]  pen_x;
    wire [8:0]  pen_y;

    // Jornada 620LX IRQ wiring on PTH:
    //   PTH[4] = IRQ4 = HD64461 companion interrupt (active-low)
    //   PTH[3] = IRQ3 = Touch pen-down interrupt (active-low)
    wire [7:0]  pth_in = {3'b111, hd64461_irq_n, ~pen_down, 3'b111};

    wire [31:0] dbg_pc, dbg_tea;
    wire [11:0] dbg_expevt;

    HS3_lite #(
        .RESET_PC   (RESET_PC),
        .BIG_ENDIAN (1'b0),    // Little-endian (SH3EL) for Windows CE / Jornada 620LX
        .DISABLE_CEN(1'b1),
        .MMU_ENABLE (1'b1)     // 128-entry 4-way BSRAM TLB enabled
    ) u_sh7709s (
        .i_POR_n    (resetn),
        .i_RST_n    (resetn),
        .i_CLK      (clk_cpu),
        .i_CEN      (1'b1),
        .i_EXTAL2   (rtc_clk),

        .o_EXT_REQ  (ext_req),
        .o_EXT_WR   (ext_wr),
        .o_EXT_SIZE (ext_size),
        .o_EXT_ADDR (ext_addr),
        .o_EXT_WDATA(ext_wdata),
        .o_EXT_WSTRB(ext_wstrb),
        .i_EXT_ACK  (ext_ack),
        .i_EXT_RDATA(ext_rdata),

        .i_NMI      (1'b0),
        .i_ADC_IRQ  (adc_irq),
        .i_SCIF_IRQ (1'b0),

        .i_PTC_I    (ptc_merged_i),
        .o_PTD_O    (ptd_o),
        .o_PTD_OE   (ptd_oe),
        .i_PTE_I    (8'hFF),
        .o_PTE_O    (pte_o),
        .o_PTE_OE   (pte_oe),
        .i_PTF_I    (ptf_merged_i),
        .i_PTH_I    (pth_in),
        .i_SCPT_I   (8'hFF),
        .o_DBG_PC   (dbg_pc),
        .o_DBG_EXPEVT(dbg_expevt),
        .o_DBG_TEA  (dbg_tea)
    );

    // -------------------------------------------------------------------------
    // External SoC Bus Decoder
    // -------------------------------------------------------------------------
    wire boot_overlay_off;
    wire scale_2x_reg;
    wire [5:0] led_sw;

    wire [2:0] ext_area = ext_addr[28:26];

    wire sel_bootrom = (ext_area == 3'd0) && !boot_overlay_off;
    wire sel_adc     = (ext_area == 3'd1) && (ext_addr[25:5] == 21'h0_000C); // 0x04000180..19F
    // Area 3 Bank 0 only (0x0C000000..0x0DFFFFFF); Bank 1 (0x0E000000..0x0FFFFFFF)
    // is unmapped so NetBSD mem_cluster_init() does not alias Bank 1 over Bank 0.
    wire sel_sdram_a = ((ext_area == 3'd3) && !ext_addr[25]) || ((ext_area == 3'd0) && boot_overlay_off);
    wire sel_hd_reg  = (ext_area == 3'd4) && !ext_addr[25];                  // 0x10000000..11FFFFFF
    wire sel_hd_fb   = (ext_area == 3'd4) &&  ext_addr[25];                  // 0x12000000..13FFFFFF (512 KiB VRAM in SDRAM)
    wire sel_sd_spi  = (ext_area == 3'd5);                                   // 0x14000000 (MicroSD SPI + SoC ctrl)
    wire sel_sdram   = sel_sdram_a || sel_hd_fb;
    wire sel_unmapped = !(sel_bootrom || sel_adc || sel_sdram || sel_hd_reg || sel_sd_spi);

    // Boot ROM (4 KiB synchronous BSRAM)
    wire [31:0] bootrom_rdata;
    reg         bootrom_ack;
    jornada_boot_rom u_boot_rom (
        .clk       (clk_cpu),
        .word_addr (ext_addr[11:2]),
        .data      (bootrom_rdata)
    );
    always @(posedge clk_cpu) begin
        if (reset) bootrom_ack <= 1'b0;
        else       bootrom_ack <= ext_req && sel_bootrom && !bootrom_ack;
    end

    // Unmapped region safe dummy ack
    reg unmapped_ack;
    always @(posedge clk_cpu) begin
        if (reset) unmapped_ack <= 1'b0;
        else       unmapped_ack <= ext_req && sel_unmapped && !unmapped_ack;
    end

    // -------------------------------------------------------------------------
    // Shared 8 MiB SDR SDRAM Arbiter (CPU + HD64461 Video Line Prefetcher)
    // Main RAM is 7.5 MiB (15 x 512 KiB blocks, 0x000000..0x77FFFF) wrapped modulo
    // 7.5 MiB so NetBSD __find_dram_shadow() sees exact 7.5 MiB and never touches
    // the top 512 KiB HD64461 framebuffer (block 15, 0x780000..0x7FFFFF).
    // -------------------------------------------------------------------------
    wire [4:0]  ram_blk       = ext_addr[23:19];
    wire [3:0]  ram_blk_mod15 = (ram_blk >= 5'd30) ? (ram_blk - 5'd30) :
                                (ram_blk >= 5'd15) ? (ram_blk - 5'd15) :
                                                      ram_blk[3:0];
    wire [20:0] cpu_sdram_waddr = sel_hd_fb ? {4'b1111, ext_addr[18:2]}
                                            : {ram_blk_mod15, ext_addr[18:2]};
    wire        sdram_cpu_ack;
    wire [31:0] sdram_cpu_rdata;
    wire        sdram_init_done;

    wire        vid_req;
    wire [20:0] vid_waddr;
    wire        vid_valid;
    wire [31:0] vid_rdata;

    jornada_sdram_arb u_sdram_arb (
        .clk_sdram       (clk_sdram),
        .clk_sdram_p     (clk_sdram_phase),
        .resetn          (resetn),

        .clk_cpu         (clk_cpu),
        .cpu_req         (ext_req && sel_sdram),
        .cpu_wr          (ext_wr),
        .cpu_waddr       (cpu_sdram_waddr),
        .cpu_wdata       (ext_wdata),
        .cpu_wstrb       (ext_wstrb),
        .cpu_ack         (sdram_cpu_ack),
        .cpu_rdata       (sdram_cpu_rdata),

        .vid_req         (vid_req),
        .vid_waddr       (vid_waddr),
        .vid_valid       (vid_valid),
        .vid_rdata       (vid_rdata),

        .sdram_init_done (sdram_init_done),

        .IO_sdram_dq     (IO_sdram_dq),
        .O_sdram_addr    (O_sdram_addr),
        .O_sdram_ba      (O_sdram_ba),
        .O_sdram_cs_n    (O_sdram_cs_n),
        .O_sdram_ras_n   (O_sdram_ras_n),
        .O_sdram_cas_n   (O_sdram_cas_n),
        .O_sdram_wen_n   (O_sdram_wen_n),
        .O_sdram_cke     (O_sdram_cke),
        .O_sdram_clk     (O_sdram_clk),
        .O_sdram_dqm     (O_sdram_dqm)
    );

    // -------------------------------------------------------------------------
    // HD64461 Companion Chip + Native 16:9 640x360 (1280x720@60) Framebuffer
    // -------------------------------------------------------------------------
    wire [10:0] x;
    wire [9:0]  y, panel_x;
    wire [8:0]  panel_y;
    wire       active, hsync, vsync, panel_active;
    jornada_vga_timing u_timing (
        .clk_pixel    (clk_pixel),
        .reset        (reset),
        .x            (x),
        .y            (y),
        .active       (active),
        .hsync        (hsync),
        .vsync        (vsync),
        .panel_active (panel_active),
        .panel_x      (panel_x),
        .panel_y      (panel_y)
    );

    wire        hd_ack;
    wire [31:0] hd_rdata;
    wire [7:0]  red_q, green_q, blue_q;

    jornada_hd64461 #(
        .CPU_CLK_HZ (24_750_000)
    ) u_hd64461 (
        .clk_cpu          (clk_cpu),
        .reset            (reset),
        .reg_req          (ext_req && sel_hd_reg),
        .reg_wr           (ext_wr),
        .reg_addr         (ext_addr[15:0]),
        .reg_wdata        (ext_wdata),
        .reg_wstrb        (ext_wstrb),
        .reg_ack          (hd_ack),
        .reg_rdata        (hd_rdata),
        .hd64461_irq_n    (hd64461_irq_n),
        .uart_tx          (usart_tx),
        .uart_rx          (usart_rx),
        .clk_sdram        (clk_sdram),
        .vid_req          (vid_req),
        .vid_waddr        (vid_waddr),
        .vid_valid        (vid_valid),
        .vid_rdata        (vid_rdata),
        .clk_pixel        (clk_pixel),
        .pix_x            (x),
        .pix_y            (y),
        .pix_active       (active),
        .pix_panel_active (panel_active),
        .pix_panel_x      (panel_x),
        .pix_panel_y      (panel_y),
        .scale_2x         (scale_2x_btn ^ scale_2x_reg),
        .pen_x            (pen_x),
        .pen_y            (pen_y),
        .pen_down         (pen_down),
        .dbg_pc           (dbg_pc),
        .dbg_expevt       (dbg_expevt),
        .dbg_tea          (dbg_tea),
        .out_r            (red_q),
        .out_g            (green_q),
        .out_b            (blue_q)
    );

    // -------------------------------------------------------------------------
    // SH7709 ADC (0x04000180..19F) + MicroSD SPI (0x14000000)
    // -------------------------------------------------------------------------
    wire        adc_ack;
    wire [31:0] adc_rdata;
    wire [7:0]  adc_wbyte = ext_wstrb[3] ? ext_wdata[31:24] :
                            ext_wstrb[2] ? ext_wdata[23:16] :
                            ext_wstrb[1] ? ext_wdata[15:8]  : ext_wdata[7:0];
    jornada_sh7709_adc u_adc (
        .clk       (clk_cpu),
        .reset     (reset),
        .reg_req   (ext_req && sel_adc),
        .reg_wr    (ext_wr),
        .reg_addr  (ext_addr[4:0]),
        .reg_wdata (adc_wbyte),
        .reg_ack   (adc_ack),
        .reg_rdata (adc_rdata),
        .pen_x     (pen_x),
        .pen_y     (pen_y[8:1]),
        .pen_down  (pen_down),
        .adc_irq   (adc_irq)
    );

    wire        sd_ack;
    wire [31:0] sd_rdata;
    wire [7:0]  last_hid_event;
    wire        usb_kb_activity;
    wire [2:0]  mouse_buttons;
    jornada_sd_spi u_sd_spi (
        .clk              (clk_cpu),
        .reset            (reset),
        .reg_req          (ext_req && sel_sd_spi),
        .reg_wr           (ext_wr),
        .reg_addr         (ext_addr[4:0]),
        .reg_wdata        (ext_wdata),
        .reg_ack          (sd_ack),
        .reg_rdata        (sd_rdata),
        .pen_x            (pen_x),
        .pen_y            (pen_y),
        .pen_down         (pen_down),
        .mouse_buttons    (mouse_buttons),
        .sdram_init_done  (sdram_init_done),
        .kbd_strobe       (usb_kb_activity),
        .last_hid_event   (last_hid_event),
        .boot_overlay_off (boot_overlay_off),
        .scale_2x_reg     (scale_2x_reg),
        .led_sw           (led_sw),
        .mmc_ncs          (mmc_ncs),
        .spi_clk          (spi_clk),
        .spi_mosi         (spi_mosi),
        .spi_miso         (spi_miso),
        .spi_pup          (spi_pup)
    );

    // Combine external bus responses
    assign ext_ack   = bootrom_ack | sdram_cpu_ack | hd_ack | adc_ack | sd_ack | unmapped_ack;
    assign ext_rdata = bootrom_ack   ? bootrom_rdata   :
                       sdram_cpu_ack ? sdram_cpu_rdata :
                       hd_ack        ? hd_rdata        :
                       adc_ack       ? adc_rdata       :
                       sd_ack        ? sd_rdata        : 32'h0000_0000;

    // -------------------------------------------------------------------------
    // RP2040 FPGA Companion SPI (USB Keyboard + USB Mouse) + PS/2 Fallback
    // -------------------------------------------------------------------------
    wire spi_sys_strobe, spi_hid_strobe, spi_osd_strobe, spi_sdc_strobe;
    wire spi_start;
    wire [7:0] spi_sys_din, spi_dout;
    wire spi_activity;
    wire sys_irq_n;

    mcu_spi u_companion_spi (
        .clk            (clk_cpu),
        .reset          (reset),
        .spi_io_ss      (mcu_spi_csn),
        .spi_io_clk     (mcu_spi_sck),
        .spi_io_din     (mcu_spi_mosi),
        .spi_io_dout    (mcu_spi_miso),
        .mcu_sys_strobe (spi_sys_strobe),
        .mcu_hid_strobe (spi_hid_strobe),
        .mcu_osd_strobe (spi_osd_strobe),
        .mcu_sdc_strobe (spi_sdc_strobe),
        .mcu_start      (spi_start),
        .mcu_sys_din    (spi_sys_din),
        .mcu_hid_din    (8'h00),
        .mcu_osd_din    (8'h00),
        .mcu_sdc_din    (8'h00),
        .mcu_dout       (spi_dout),
        .spi_activity   (spi_activity)
    );

    wire [1:0] companion_leds_u;
    sysctrl_pc u_companion_sys (
        .clk            (clk_cpu),
        .reset          (reset),
        .data_in_strobe (spi_sys_strobe),
        .data_in_start  (spi_start),
        .data_in        (spi_dout),
        .data_out       (spi_sys_din),
        .buttons        (BTN),
        .hid_irq_n      (1'b1),
        .sdc_irq_n      (1'b1),
        .int_out_n      (sys_irq_n),
        .leds           (companion_leds_u)
    );
    assign mcu_spi_irq = sys_irq_n;

    // USB Keyboard -> Jornada 8x16 PFC matrix
    jornada_companion_kbd u_usb_kbd (
        .clk            (clk_cpu),
        .reset          (reset),
        .data_strobe    (spi_hid_strobe),
        .data_start     (spi_start),
        .data_in        (spi_dout),
        .ptd_o          (ptd_o),
        .ptd_oe         (ptd_oe),
        .pte_o          (pte_o),
        .pte_oe         (pte_oe),
        .ptc_i          (ptc_usb_i),
        .ptf_i          (ptf_usb_i),
        .key_activity   (usb_kb_activity),
        .last_hid_event (last_hid_event)
    );

    // Direct PS/2 Keyboard fallback -> Jornada 8x16 PFC matrix
    wire ps2_kb_activity, ps2_frame_err;
    jornada_ps2_keyboard u_ps2_kbd (
        .clk          (clk_cpu),
        .reset        (reset),
        .ps2_clk      (ps2_kb_clk),
        .ps2_data     (ps2_kb_dat),
        .ptd_o        (ptd_o),
        .ptd_oe       (ptd_oe),
        .pte_o        (pte_o),
        .pte_oe       (pte_oe),
        .ptc_i        (ptc_ps2_i),
        .ptf_i        (ptf_ps2_i),
        .key_activity (ps2_kb_activity),
        .frame_error  (ps2_frame_err)
    );

    // USB Mouse -> Jornada pen coordinates
    wire mouse_event;
    wire signed [8:0] mouse_dx, mouse_dy;
    jornada_companion_mouse u_mouse_packet (
        .clk          (clk_cpu),
        .reset        (reset),
        .data_strobe  (spi_hid_strobe),
        .data_start   (spi_start),
        .data_in      (spi_dout),
        .event_strobe (mouse_event),
        .buttons      (mouse_buttons),
        .dx           (mouse_dx),
        .dy           (mouse_dy)
    );

    jornada_mouse_touch u_touch (
        .clk          (clk_cpu),
        .reset        (reset),
        .event_strobe (mouse_event),
        .buttons      (mouse_buttons),
        .dx           (mouse_dx),
        .dy           (mouse_dy),
        .pen_x        (pen_x),
        .pen_y        (pen_y),
        .pen_down     (pen_down)
    );

    // -------------------------------------------------------------------------
    // HDMI TMDS Output (3-cycle sync delay matches HD64461 3-stage pixel pipe)
    // -------------------------------------------------------------------------
    reg [2:0] hs_d, vs_d, de_d;
    always @(posedge clk_pixel) begin
        hs_d <= {hs_d[1:0], hsync};
        vs_d <= {vs_d[1:0], vsync};
        de_d <= {de_d[1:0], active};
    end

    reg [3:0] hdmi_reset_sync = 4'b0000;
    always @(posedge clk_pixel or posedge reset) begin
        if (reset) hdmi_reset_sync <= 4'b0000;
        else       hdmi_reset_sync <= {hdmi_reset_sync[2:0], 1'b1};
    end
    wire hdmi_resetn = hdmi_reset_sync[3];

    reg [1:0] serdes_reset_sync = 2'b11;
    always @(posedge clk_pixel_5x or negedge hdmi_resetn) begin
        if (!hdmi_resetn) serdes_reset_sync <= 2'b11;
        else              serdes_reset_sync <= {serdes_reset_sync[0], 1'b0};
    end
    wire serdes_reset = serdes_reset_sync[1];

    wire [9:0] tmds_r, tmds_g, tmds_b;
    svo_tmds enc_b (
        .clk(clk_pixel), .resetn(hdmi_resetn), .de(de_d[2]),
        .ctrl({vs_d[2], hs_d[2]}), .din(blue_q), .dout(tmds_b)
    );
    svo_tmds enc_g (
        .clk(clk_pixel), .resetn(hdmi_resetn), .de(de_d[2]),
        .ctrl(2'b00), .din(green_q), .dout(tmds_g)
    );
    svo_tmds enc_r (
        .clk(clk_pixel), .resetn(hdmi_resetn), .de(de_d[2]),
        .ctrl(2'b00), .din(red_q), .dout(tmds_r)
    );

    wire [2:0] tmds_serial;
    OSER10 hdmi_serdes0 (
        .Q(tmds_serial[0]),
        .D0(tmds_b[0]), .D1(tmds_b[1]), .D2(tmds_b[2]), .D3(tmds_b[3]), .D4(tmds_b[4]),
        .D5(tmds_b[5]), .D6(tmds_b[6]), .D7(tmds_b[7]), .D8(tmds_b[8]), .D9(tmds_b[9]),
        .PCLK(clk_pixel), .FCLK(clk_pixel_5x), .RESET(serdes_reset)
    );
    OSER10 hdmi_serdes1 (
        .Q(tmds_serial[1]),
        .D0(tmds_g[0]), .D1(tmds_g[1]), .D2(tmds_g[2]), .D3(tmds_g[3]), .D4(tmds_g[4]),
        .D5(tmds_g[5]), .D6(tmds_g[6]), .D7(tmds_g[7]), .D8(tmds_g[8]), .D9(tmds_g[9]),
        .PCLK(clk_pixel), .FCLK(clk_pixel_5x), .RESET(serdes_reset)
    );
    OSER10 hdmi_serdes2 (
        .Q(tmds_serial[2]),
        .D0(tmds_r[0]), .D1(tmds_r[1]), .D2(tmds_r[2]), .D3(tmds_r[3]), .D4(tmds_r[4]),
        .D5(tmds_r[5]), .D6(tmds_r[6]), .D7(tmds_r[7]), .D8(tmds_r[8]), .D9(tmds_r[9]),
        .PCLK(clk_pixel), .FCLK(clk_pixel_5x), .RESET(serdes_reset)
    );

    wire tmds_clk_serial;
    OSER10 hdmi_serdes_clk (
        .Q(tmds_clk_serial),
        .D0(1'b1), .D1(1'b1), .D2(1'b1), .D3(1'b1), .D4(1'b1),
        .D5(1'b0), .D6(1'b0), .D7(1'b0), .D8(1'b0), .D9(1'b0),
        .PCLK(clk_pixel), .FCLK(clk_pixel_5x), .RESET(serdes_reset)
    );

    ELVDS_OBUF hdmi_buf_clk (.I(tmds_clk_serial), .O(tmds_clk_p), .OB(tmds_clk_n));
    ELVDS_OBUF hdmi_buf0    (.I(tmds_serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    ELVDS_OBUF hdmi_buf1    (.I(tmds_serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    ELVDS_OBUF hdmi_buf2    (.I(tmds_serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));

    // Active-low board LEDs
    assign LED[0] = ~sdram_init_done;
    assign LED[1] = ~ext_req;
    assign LED[2] = mmc_ncs;
    assign LED[3] = ~(spi_activity | usb_kb_activity | ps2_kb_activity);
    assign LED[4] = ~pen_down;
    assign LED[5] = hd64461_irq_n;

endmodule

`default_nettype wire
