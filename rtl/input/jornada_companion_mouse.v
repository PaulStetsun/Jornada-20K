// Parses the MiSTle FPGA Companion HID mouse packet.
// SPI payload format: target=1, command=2, then buttons, dx, dy.
// dx/dy are signed 8-bit USB HID relative movement values.
module jornada_companion_mouse (
    input  wire       clk,
    input  wire       reset,
    input  wire       data_strobe,
    input  wire       data_start,
    input  wire [7:0] data_in,
    output reg        event_strobe,
    output reg [2:0]  buttons,
    output reg signed [8:0] dx,
    output reg signed [8:0] dy
);
    reg [7:0] command;
    reg [1:0] byte_index;
    reg signed [8:0] dx_latched;

    always @(posedge clk) begin
        if (reset) begin
            command <= 0;
            byte_index <= 0;
            event_strobe <= 0;
            buttons <= 0;
            dx <= 0;
            dy <= 0;
            dx_latched <= 0;
        end else begin
            event_strobe <= 0;
            if (data_strobe) begin
                if (data_start) begin
                    command <= data_in;
                    byte_index <= 0;
                end else if (command == 8'd2) begin
                    case (byte_index)
                        0: buttons <= data_in[2:0];
                        1: dx_latched <= {data_in[7], data_in};
                        2: begin
                            dx <= dx_latched;
                            // USB HID positive Y is down; keep screen coordinates down-positive.
                            dy <= {data_in[7], data_in};
                            event_strobe <= 1;
                        end
                    endcase
                    if (byte_index != 2) byte_index <= byte_index + 1'b1;
                end
            end
        end
    end
endmodule
