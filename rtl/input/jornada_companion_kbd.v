`default_nettype wire

// Translates MiSTle FPGA Companion USB HID keyboard packets (SPI target=1, cmd=1)
// directly into the HP Jornada 620LX 8x16 PFC keyboard matrix (PTC/PTF sense
// when SH7709 scans PTD/PTE columns). Also merges with direct PS/2 matrix inputs.
module jornada_companion_kbd (
    input  wire       clk,
    input  wire       reset,

    // From mcu_spi (SPI_TARGET_HID)
    input  wire       data_strobe,
    input  wire       data_start,
    input  wire [7:0] data_in,

    // SH7709 PFC column drive (active-low open-collector)
    input  wire [7:0] ptd_o,
    input  wire [7:0] ptd_oe,
    input  wire [7:0] pte_o,
    input  wire [7:0] pte_oe,

    // Active-low matrix row sense outputs (AND with PS/2 matrix outputs)
    output wire [7:0] ptc_i,
    output wire [7:0] ptf_i,

    output reg        key_activity,
    output reg  [7:0] last_hid_event
);

    reg [7:0]   command;
    reg [2:0]   byte_cnt;
    reg [127:0] matrix_keys;

    // USB HID Usage ID (7-bit) -> Jornada 620LX matrix index (col*16 + row)
    function [7:0] hid_to_matrix;
        input [6:0] hid;
        begin
            case (hid)
                // Letters A..Z
                7'h04: hid_to_matrix = 8'd68;  // A
                7'h05: hid_to_matrix = 8'd30;  // B
                7'h06: hid_to_matrix = 8'd25;  // C
                7'h07: hid_to_matrix = 8'd73;  // D
                7'h08: hid_to_matrix = 8'd105; // E
                7'h09: hid_to_matrix = 8'd74;  // F
                7'h0A: hid_to_matrix = 8'd78;  // G
                7'h0B: hid_to_matrix = 8'd79;  // H
                7'h0C: hid_to_matrix = 8'd108; // I
                7'h0D: hid_to_matrix = 8'd77;  // J
                7'h0E: hid_to_matrix = 8'd76;  // K
                7'h0F: hid_to_matrix = 8'd75;  // L
                7'h10: hid_to_matrix = 8'd29;  // M
                7'h11: hid_to_matrix = 8'd31;  // N
                7'h12: hid_to_matrix = 8'd107; // O
                7'h13: hid_to_matrix = 8'd96;  // P
                7'h14: hid_to_matrix = 8'd100; // Q
                7'h15: hid_to_matrix = 8'd106; // R
                7'h16: hid_to_matrix = 8'd72;  // S
                7'h17: hid_to_matrix = 8'd110; // T
                7'h18: hid_to_matrix = 8'd109; // U
                7'h19: hid_to_matrix = 8'd26;  // V
                7'h1A: hid_to_matrix = 8'd104; // W
                7'h1B: hid_to_matrix = 8'd24;  // X
                7'h1C: hid_to_matrix = 8'd111; // Y
                7'h1D: hid_to_matrix = 8'd20;  // Z
                // Numbers 1..0
                7'h1E: hid_to_matrix = 8'd116; // 1
                7'h1F: hid_to_matrix = 8'd120; // 2
                7'h20: hid_to_matrix = 8'd121; // 3
                7'h21: hid_to_matrix = 8'd122; // 4
                7'h22: hid_to_matrix = 8'd126; // 5
                7'h23: hid_to_matrix = 8'd127; // 6
                7'h24: hid_to_matrix = 8'd125; // 7
                7'h25: hid_to_matrix = 8'd124; // 8
                7'h26: hid_to_matrix = 8'd123; // 9
                7'h27: hid_to_matrix = 8'd112; // 0
                // Control & punctuation
                7'h28: hid_to_matrix = 8'd18;  // Enter
                7'h29: hid_to_matrix = 8'd4;   // Esc
                7'h2A: hid_to_matrix = 8'd98;  // Backspace
                7'h2B: hid_to_matrix = 8'd84;  // Tab
                7'h2C: hid_to_matrix = 8'd58;  // Space
                7'h2D: hid_to_matrix = 8'd113; // -
                7'h2E: hid_to_matrix = 8'd114; // =
                7'h2F: hid_to_matrix = 8'd97;  // [
                7'h30: hid_to_matrix = 8'd65;  // ]
                7'h31: hid_to_matrix = 8'd66;  // \
                7'h33: hid_to_matrix = 8'd64;  // ;
                7'h34: hid_to_matrix = 8'd17;  // '
                7'h35: hid_to_matrix = 8'd50;  // `
                7'h36: hid_to_matrix = 8'd28;  // ,
                7'h37: hid_to_matrix = 8'd27;  // .
                7'h38: hid_to_matrix = 8'd16;  // /
                7'h39: hid_to_matrix = 8'd0;   // Caps Lock
                // Function keys F1..F11
                7'h3A: hid_to_matrix = 8'd8;   // F1
                7'h3B: hid_to_matrix = 8'd9;   // F2
                7'h3C: hid_to_matrix = 8'd10;  // F3
                7'h3D: hid_to_matrix = 8'd14;  // F4
                7'h3E: hid_to_matrix = 8'd15;  // F5
                7'h3F: hid_to_matrix = 8'd13;  // F6
                7'h40: hid_to_matrix = 8'd12;  // F7
                7'h41: hid_to_matrix = 8'd11;  // F8
                7'h42: hid_to_matrix = 8'd42;  // F9
                7'h43: hid_to_matrix = 8'd40;  // F10
                7'h44: hid_to_matrix = 8'd93;  // F11
                // Arrows -> Jornada cursor positions
                7'h4F: hid_to_matrix = 8'd33;  // Right
                7'h50: hid_to_matrix = 8'd43;  // Left
                7'h51: hid_to_matrix = 8'd32;  // Down
                7'h52: hid_to_matrix = 8'd80;  // Up
                // Modifiers (RP2040 Companion encodes modifiers at 0x68..0x6F or standard 0xE0..0xE7 masked to 7-bit 0x60..0x67)
                7'h60: hid_to_matrix = 8'd2;   // Left Ctrl
                7'h61: hid_to_matrix = 8'd89;  // Left Shift
                7'h62: hid_to_matrix = 8'd46;  // Left Alt
                7'h65: hid_to_matrix = 8'd82;  // Right Shift
                default: hid_to_matrix = 8'hFF;
            endcase
        end
    endfunction

    wire [7:0] mapped_idx = hid_to_matrix(data_in[6:0]);
    wire       is_release = data_in[7];

    always @(posedge clk) begin
        if (reset) begin
            command        <= 8'd0;
            byte_cnt       <= 3'd0;
            matrix_keys    <= 128'd0;
            key_activity   <= 1'b0;
            last_hid_event <= 8'd0;
        end else begin
            key_activity <= 1'b0;
            if (data_strobe) begin
                if (data_start) begin
                    command  <= data_in;
                    byte_cnt <= 3'd0;
                end else begin
                    if (byte_cnt != 3'd7)
                        byte_cnt <= byte_cnt + 3'd1;
                    // Match Next186 hid_pc.v: only byte 0 of CMD 1 carries {release, hid_usage[6:0]};
                    // trailing PS/2 compatibility bytes in the same SPI frame must be ignored.
                    if (command == 8'd1 && byte_cnt == 3'd0) begin
                        key_activity   <= 1'b1;
                        last_hid_event <= data_in;
                        if (mapped_idx != 8'hFF)
                            matrix_keys[mapped_idx[6:0]] <= ~is_release;
                    end
                end
            end
        end
    end

    // Column drive detection (matching jornada_ps2_keyboard.v)
    wire col0_low = ptd_oe[1] && !ptd_o[1];
    wire col1_low = ptd_oe[5] && !ptd_o[5];
    wire col2_low = ptd_oe[7] && !ptd_o[7];
    wire col3_low = pte_oe[0] && !pte_o[0];
    wire col4_low = pte_oe[1] && !pte_o[1];
    wire col5_low = pte_oe[3] && !pte_o[3];
    wire col6_low = pte_oe[6] && !pte_o[6];
    wire col7_low = pte_oe[7] && !pte_o[7];

    wire [15:0] pressed_rows =
        (col0_low ? matrix_keys[ 15:  0] : 16'd0) |
        (col1_low ? matrix_keys[ 31: 16] : 16'd0) |
        (col2_low ? matrix_keys[ 47: 32] : 16'd0) |
        (col3_low ? matrix_keys[ 63: 48] : 16'd0) |
        (col4_low ? matrix_keys[ 79: 64] : 16'd0) |
        (col5_low ? matrix_keys[ 95: 80] : 16'd0) |
        (col6_low ? matrix_keys[111: 96] : 16'd0) |
        (col7_low ? matrix_keys[127:112] : 16'd0);

    assign ptc_i = ~pressed_rows[7:0];
    assign ptf_i = ~pressed_rows[15:8];

endmodule

`default_nettype wire
