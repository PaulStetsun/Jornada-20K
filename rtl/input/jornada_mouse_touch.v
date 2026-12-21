// Mouse-to-pen adapter for the Jornada-20K native 16:9 640x360 logical panel.
// Coordinates are logical panel coordinates (0..639 x 0..359).
module jornada_mouse_touch (
    input  wire clk,
    input  wire reset,
    input  wire event_strobe,
    input  wire [2:0] buttons,
    input  wire signed [8:0] dx,
    input  wire signed [8:0] dy,
    output reg [9:0] pen_x,
    output reg [8:0] pen_y,
    output wire pen_down
);
    wire signed [11:0] current_x = $signed({2'b00, pen_x});
    wire signed [11:0] current_y = $signed({3'b000, pen_y});
    wire signed [11:0] dx_ext    = {{3{dx[8]}}, dx};
    wire signed [11:0] dy_ext    = {{3{dy[8]}}, dy};
    wire signed [11:0] next_x    = current_x + dx_ext;
    wire signed [11:0] next_y    = current_y + dy_ext;
    assign pen_down = buttons[0];

    always @(posedge clk) begin
        if (reset) begin
            pen_x <= 10'd320;
            pen_y <= 9'd180;
        end else if (event_strobe) begin
            if (next_x < 0)        pen_x <= 10'd0;
            else if (next_x > 639) pen_x <= 10'd639;
            else                   pen_x <= next_x[9:0];

            if (next_y < 0)        pen_y <= 9'd0;
            else if (next_y > 359) pen_y <= 9'd359;
            else                   pen_y <= next_y[8:0];
        end
    end
endmodule
