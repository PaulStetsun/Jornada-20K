// First hardware milestone: HDMI + Companion mouse + Jornada 640x240 panel area.
// The CPU/SDRAM/CE SoC is intentionally not connected in this milestone.
module jornada_bringup_top (
    input wire clk27M,
    input wire [1:0] BTN,
    input wire mcu_spi_csn,
    input wire mcu_spi_sck,
    input wire mcu_spi_mosi,
    output wire mcu_spi_miso,
    output wire mcu_spi_irq,
    output wire tmds_clk_n,
    output wire tmds_clk_p,
    output wire [2:0] tmds_d_n,
    output wire [2:0] tmds_d_p,
    output wire [5:0] LED
);
    wire reset = BTN[1];
    wire clk_pixel, clk_5x, pll_lock;
    Gowin_rPLL2 u_video_pll (
        .clkout(clk_5x), .lock(pll_lock), .clkin(clk27M), .reset(reset)
    );
    Gowin_CLKDIV u_video_div (
        .clkout(clk_pixel), .hclkin(clk_5x), .resetn(pll_lock)
    );

    reg [17:0] por_count = 0;
    reg reset_sync = 1;
    always @(posedge clk27M) begin
        if (reset || !pll_lock) begin
            por_count <= 0;
            reset_sync <= 1;
        end else if (por_count != 18'h3ffff) begin
            por_count <= por_count + 1'b1;
            reset_sync <= 1;
        end else reset_sync <= 0;
    end
    wire core_reset = reset_sync;

    wire spi_sys_strobe, spi_hid_strobe, spi_osd_strobe, spi_sdc_strobe;
    wire spi_start;
    wire [7:0] spi_sys_din, spi_hid_din, spi_osd_din, spi_sdc_din;
    wire [7:0] spi_dout;
    wire spi_activity;

    // Unused Companion targets return zero. Target 1 is the HID endpoint.
    assign spi_sys_din = 0;
    assign spi_osd_din = 0;
    assign spi_sdc_din = 0;
    mcu_spi u_companion_spi (
        .clk(clk_pixel), .reset(core_reset),
        .spi_io_ss(mcu_spi_csn), .spi_io_clk(mcu_spi_sck),
        .spi_io_din(mcu_spi_mosi), .spi_io_dout(mcu_spi_miso),
        .mcu_sys_strobe(spi_sys_strobe), .mcu_hid_strobe(spi_hid_strobe),
        .mcu_osd_strobe(spi_osd_strobe), .mcu_sdc_strobe(spi_sdc_strobe),
        .mcu_start(spi_start),
        .mcu_sys_din(spi_sys_din), .mcu_hid_din(spi_hid_din),
        .mcu_osd_din(spi_osd_din), .mcu_sdc_din(spi_sdc_din),
        .mcu_dout(spi_dout), .spi_activity(spi_activity)
    );
    // Companion protocol's HID target uses the shared byte stream.
    assign spi_hid_din = 0;
    assign mcu_spi_irq = 1'b1;

    wire mouse_event;
    wire [2:0] mouse_buttons;
    wire signed [8:0] mouse_dx, mouse_dy;
    jornada_companion_mouse u_mouse_packet (
        .clk(clk_pixel), .reset(core_reset),
        .data_strobe(spi_hid_strobe), .data_start(spi_start),
        .data_in(spi_dout), .event_strobe(mouse_event),
        .buttons(mouse_buttons), .dx(mouse_dx), .dy(mouse_dy)
    );

    wire [9:0] pen_x;
    wire [7:0] pen_y;
    wire pen_down;
    jornada_mouse_touch u_touch (
        .clk(clk_pixel), .reset(core_reset),
        .event_strobe(mouse_event), .buttons(mouse_buttons),
        .dx(mouse_dx), .dy(mouse_dy),
        .pen_x(pen_x), .pen_y(pen_y), .pen_down(pen_down)
    );

    wire [9:0] x;
    wire [9:0] y;
    wire active, hsync, vsync, panel_active;
    wire [9:0] panel_x;
    wire [8:0] panel_y;
    jornada_vga_timing u_timing (
        .clk_pixel(clk_pixel), .reset(core_reset),
        .x(x), .y(y), .active(active), .hsync(hsync), .vsync(vsync),
        .panel_active(panel_active), .panel_x(panel_x), .panel_y(panel_y)
    );

    wire [7:0] r, g, b;
    jornada_test_pattern u_pattern (
        .x(x), .y(y), .active(active), .panel_active(panel_active),
        .pen_x(pen_x), .pen_y(pen_y), .red(r), .green(g), .blue(b)
    );

    reg [7:0] r_q, g_q, b_q;
    reg hs_q, vs_q, de_q;
    always @(posedge clk_pixel) begin
        r_q <= r; g_q <= g; b_q <= b;
        hs_q <= hsync; vs_q <= vsync; de_q <= active;
    end

    // Release the OSER10 reset synchronously in its 5x clock domain.
    reg [1:0] serdes_reset_sync = 2'b11;
    always @(posedge clk_5x or posedge core_reset) begin
        if (core_reset) serdes_reset_sync <= 2'b11;
        else serdes_reset_sync <= {serdes_reset_sync[0], 1'b0};
    end
    wire serdes_reset = serdes_reset_sync[1];

    wire [9:0] tmds_r, tmds_g, tmds_b;
    svo_tmds enc_b (.clk(clk_pixel), .resetn(!core_reset), .de(de_q),
                    .ctrl({vs_q, hs_q}), .din(b_q), .dout(tmds_b));
    svo_tmds enc_g (.clk(clk_pixel), .resetn(!core_reset), .de(de_q),
                    .ctrl(2'b00), .din(g_q), .dout(tmds_g));
    svo_tmds enc_r (.clk(clk_pixel), .resetn(!core_reset), .de(de_q),
                    .ctrl(2'b00), .din(r_q), .dout(tmds_r));

    wire [2:0] tmds_serial;
    OSER10 ser_b (
        .Q(tmds_serial[0]), .D0(tmds_b[0]), .D1(tmds_b[1]),
        .D2(tmds_b[2]), .D3(tmds_b[3]), .D4(tmds_b[4]),
        .D5(tmds_b[5]), .D6(tmds_b[6]), .D7(tmds_b[7]),
        .D8(tmds_b[8]), .D9(tmds_b[9]),
        .PCLK(clk_pixel), .FCLK(clk_5x), .RESET(serdes_reset)
    );
    OSER10 ser_g (
        .Q(tmds_serial[1]), .D0(tmds_g[0]), .D1(tmds_g[1]),
        .D2(tmds_g[2]), .D3(tmds_g[3]), .D4(tmds_g[4]),
        .D5(tmds_g[5]), .D6(tmds_g[6]), .D7(tmds_g[7]),
        .D8(tmds_g[8]), .D9(tmds_g[9]),
        .PCLK(clk_pixel), .FCLK(clk_5x), .RESET(serdes_reset)
    );
    OSER10 ser_r (
        .Q(tmds_serial[2]), .D0(tmds_r[0]), .D1(tmds_r[1]),
        .D2(tmds_r[2]), .D3(tmds_r[3]), .D4(tmds_r[4]),
        .D5(tmds_r[5]), .D6(tmds_r[6]), .D7(tmds_r[7]),
        .D8(tmds_r[8]), .D9(tmds_r[9]),
        .PCLK(clk_pixel), .FCLK(clk_5x), .RESET(serdes_reset)
    );
    ELVDS_OBUF ob_clk (.I(clk_pixel), .O(tmds_clk_p), .OB(tmds_clk_n));
    ELVDS_OBUF ob_b (.I(tmds_serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    ELVDS_OBUF ob_g (.I(tmds_serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    ELVDS_OBUF ob_r (.I(tmds_serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));

    assign LED = {~pen_down, ~spi_activity, 4'b1111};
endmodule
