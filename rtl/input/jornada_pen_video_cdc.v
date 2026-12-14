// Coherent transfer of slow HID pen coordinates into the HDMI pixel domain.
// Source coordinates remain stable until the next mouse report; a toggle
// handshake prevents a partially updated X/Y pair from being sampled.
module jornada_pen_video_cdc (
    input  wire       clk_source,
    input  wire       clk_video,
    input  wire       reset,
    input  wire       source_update,
    input  wire [9:0] source_x,
    input  wire [7:0] source_y,
    input  wire       source_down,
    output reg  [9:0] video_x,
    output reg  [7:0] video_y,
    output reg        video_down
);
    reg [9:0] held_x;
    reg [7:0] held_y;
    reg held_down;
    reg update_toggle;

    always @(posedge clk_source or posedge reset) begin
        if (reset) begin
            held_x <= 10'd320;
            held_y <= 8'd120;
            held_down <= 1'b0;
            update_toggle <= 1'b0;
        end else if (source_update) begin
            held_x <= source_x;
            held_y <= source_y;
            held_down <= source_down;
            update_toggle <= ~update_toggle;
        end
    end

    reg toggle_meta;
    reg toggle_sync;
    reg toggle_seen;

    always @(posedge clk_video or posedge reset) begin
        if (reset) begin
            toggle_meta <= 1'b0;
            toggle_sync <= 1'b0;
            toggle_seen <= 1'b0;
            video_x <= 10'd320;
            video_y <= 8'd120;
            video_down <= 1'b0;
        end else begin
            toggle_meta <= update_toggle;
            toggle_sync <= toggle_meta;
            if (toggle_sync != toggle_seen) begin
                // The held bus has been stable for at least two video clocks.
                video_x <= held_x;
                video_y <= held_y;
                video_down <= held_down;
                toggle_seen <= toggle_sync;
            end
        end
    end
endmodule
