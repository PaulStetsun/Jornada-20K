// Jornada-20K: Native 16:9 1280x720p60 (CEA-861) raster timing (74.25 MHz pixel clock).
// Logical panel is 640x360 (crisp 2x2 integer scale into 1280x720).
module jornada_vga_timing (
    input  wire        clk_pixel,
    input  wire        reset,
    output reg  [10:0] x,
    output reg  [9:0]  y,
    output wire        active,
    output wire        hsync,
    output wire        vsync,
    output wire        panel_active,
    output wire [9:0]  panel_x,
    output wire [8:0]  panel_y
);
    localparam H_ACTIVE = 1280, H_FRONT = 110, H_SYNC = 40, H_BACK = 220;
    localparam H_TOTAL  = H_ACTIVE + H_FRONT + H_SYNC + H_BACK; // 1650
    localparam V_ACTIVE = 720,  V_FRONT = 5,   V_SYNC = 5,  V_BACK = 20;
    localparam V_TOTAL  = V_ACTIVE + V_FRONT + V_SYNC + V_BACK; // 750

    always @(posedge clk_pixel) begin
        if (reset) begin
            x <= 11'd0;
            y <= 10'd0;
        end else if (x == H_TOTAL - 1) begin
            x <= 11'd0;
            if (y == V_TOTAL - 1) y <= 10'd0;
            else                  y <= y + 10'd1;
        end else begin
            x <= x + 11'd1;
        end
    end

    assign active       = (x < H_ACTIVE) && (y < V_ACTIVE);
    // CEA-861 720p60 uses positive HSYNC / VSYNC polarity
    assign hsync        = (x >= H_ACTIVE + H_FRONT) && (x < H_ACTIVE + H_FRONT + H_SYNC);
    assign vsync        = (y >= V_ACTIVE + V_FRONT) && (y < V_ACTIVE + V_FRONT + V_SYNC);

    // Native 16:9 logical framebuffer: 640x360 (2x2 integer scaled to 1280x720)
    assign panel_active = active;
    assign panel_x      = x[10:1];
    assign panel_y      = y[9:1];
endmodule
