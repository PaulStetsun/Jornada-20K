// Colourful Jornada-shaped bring-up pattern and software-independent pointer.
module jornada_test_pattern (
    input wire [9:0] x,
    input wire [8:0] y,
    input wire active,
    input wire panel_active,
    input wire [9:0] pen_x,
    input wire [7:0] pen_y,
    output reg [7:0] red,
    output reg [7:0] green,
    output reg [7:0] blue
);
    wire cursor_v = (x == (pen_x + 10'd1)) ||
                    (x == (pen_x + 10'd2)) ||
                    (x == (pen_x + 10'd3));
    wire cursor_h = (y >= (pen_y + 9'd120)) &&
                    (y <  (pen_y + 9'd136));
    wire cursor_body = panel_active && cursor_v && cursor_h;

    always @* begin
        red = 0; green = 0; blue = 0;
        if (active && panel_active) begin
            // A restrained blue/teal desktop gradient with a top status strip.
            if (y < 9'd136) begin
                red = 8'h12; green = 8'h35; blue = 8'h58;
            end else begin
                red = 8'h18 + {3'b0, x[9:5]};
                green = 8'h60 + {2'b0, y[8:3]};
                blue = 8'h88 + {2'b0, x[9:4]};
            end
            // Subtle panel grid and colour accents.
            if ((x[6:0] == 0) || (y[5:0] == 0)) begin
                red = red >> 1; green = green >> 1; blue = blue >> 1;
            end
            if ((x > 80 && x < 560) && (y > 190 && y < 300)) begin
                if ((x[5:0] < 2) || (y[5:0] < 2)) begin
                    red = 8'h20; green = 8'hC0; blue = 8'hD0;
                end
            end
        end
        // White pointer with dark outline.
        if (active && cursor_body) begin
            if (x == pen_x + 10'd1 || y == pen_y + 9'd120)
                begin red=8'h10; green=8'h10; blue=8'h18; end
            else begin red=8'hF8; green=8'hF8; blue=8'hF0; end
        end
    end
endmodule
