// Jornada-20K: 640x480p60 raster timing (25.2 MHz pixel clock).
// Active display is centred 640x240 Jornada panel area.
module jornada_vga_timing (
    input  wire       clk_pixel,
    input  wire       reset,
    output reg [9:0]  x,
    output reg [9:0]  y,
    output wire       active,
    output wire       hsync,
    output wire       vsync,
    output wire       panel_active,
    output wire [9:0] panel_x,
    output wire [8:0] panel_y
);
    localparam H_ACTIVE=640, H_FRONT=16, H_SYNC=96, H_BACK=48;
    localparam H_TOTAL=H_ACTIVE+H_FRONT+H_SYNC+H_BACK;
    localparam V_ACTIVE=480, V_FRONT=10, V_SYNC=2, V_BACK=33;
    localparam V_TOTAL=V_ACTIVE+V_FRONT+V_SYNC+V_BACK;

    always @(posedge clk_pixel) begin
        if (reset) begin x <= 0; y <= 0; end
        else if (x == H_TOTAL-1) begin
            x <= 0;
            if (y == V_TOTAL-1) y <= 0;
            else y <= y + 1'b1;
        end else x <= x + 1'b1;
    end

    assign active = (x < H_ACTIVE) && (y < V_ACTIVE);
    assign hsync = !((x >= H_ACTIVE+H_FRONT) &&
                     (x < H_ACTIVE+H_FRONT+H_SYNC));
    assign vsync = !((y >= V_ACTIVE+V_FRONT) &&
                     (y < V_ACTIVE+V_FRONT+V_SYNC));

    // Jornada logical panel: 640x240, centred vertically in 640x480.
    assign panel_active = active && (y >= 120) && (y < 360);
    wire [9:0] panel_y_full = y - 10'd120;
    assign panel_x = x;
    assign panel_y = panel_y_full[8:0];
endmodule
