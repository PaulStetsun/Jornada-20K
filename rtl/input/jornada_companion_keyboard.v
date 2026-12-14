// MiSTle FPGA Companion HID keyboard -> HP Jornada 620LX matrix.
//
// Companion protocol (HID target):
//   command 1: one payload byte per key transition
//     bit 7 = 1 release, 0 press
//     bits 6:0 = USB HID usage (0x68..0x6F are modifier aliases)
//
// The SH7709 does not have an IBM-PC 8042 keyboard controller. The Jornada
// keyboard is an 8-column x 16-row matrix, so HID transitions are converted
// into the same matrix contacts that the real keyboard would close.
// This block runs in the SH7709 clock domain with mcu_spi.
module jornada_companion_keyboard (
    input  wire       clk,
    input  wire       reset,
    input  wire       data_strobe,
    input  wire       data_start,
    input  wire [7:0] data_in,

    input  wire [7:0] ptd_o,
    input  wire [7:0] ptd_oe,
    input  wire [7:0] pte_o,
    input  wire [7:0] pte_oe,

    output reg  [7:0] ptc_i,
    output reg  [7:0] ptf_i,
    output reg        key_activity
);

    reg [7:0] command;
    reg [127:0] matrix_keys;
    reg [15:0] selected_column;
    reg scan_selected;

    function [7:0] hid_to_set2;
        input [6:0] hid;
        begin
            hid_to_set2 = 8'h00;
            case (hid)
                7'h04: hid_to_set2 = 8'h1C; // A
                7'h05: hid_to_set2 = 8'h32; // B
                7'h06: hid_to_set2 = 8'h21; // C
                7'h07: hid_to_set2 = 8'h23; // D
                7'h08: hid_to_set2 = 8'h24; // E
                7'h09: hid_to_set2 = 8'h2B; // F
                7'h0A: hid_to_set2 = 8'h34; // G
                7'h0B: hid_to_set2 = 8'h33; // H
                7'h0C: hid_to_set2 = 8'h43; // I
                7'h0D: hid_to_set2 = 8'h3B; // J
                7'h0E: hid_to_set2 = 8'h42; // K
                7'h0F: hid_to_set2 = 8'h4B; // L
                7'h10: hid_to_set2 = 8'h3A; // M
                7'h11: hid_to_set2 = 8'h31; // N
                7'h12: hid_to_set2 = 8'h44; // O
                7'h13: hid_to_set2 = 8'h4D; // P
                7'h14: hid_to_set2 = 8'h15; // Q
                7'h15: hid_to_set2 = 8'h2D; // R
                7'h16: hid_to_set2 = 8'h1B; // S
                7'h17: hid_to_set2 = 8'h2C; // T
                7'h18: hid_to_set2 = 8'h3C; // U
                7'h19: hid_to_set2 = 8'h2A; // V
                7'h1A: hid_to_set2 = 8'h1D; // W
                7'h1B: hid_to_set2 = 8'h22; // X
                7'h1C: hid_to_set2 = 8'h35; // Y
                7'h1D: hid_to_set2 = 8'h1A; // Z
                7'h1E: hid_to_set2 = 8'h16; // 1
                7'h1F: hid_to_set2 = 8'h1E; // 2
                7'h20: hid_to_set2 = 8'h26; // 3
                7'h21: hid_to_set2 = 8'h25; // 4
                7'h22: hid_to_set2 = 8'h2E; // 5
                7'h23: hid_to_set2 = 8'h36; // 6
                7'h24: hid_to_set2 = 8'h3D; // 7
                7'h25: hid_to_set2 = 8'h3E; // 8
                7'h26: hid_to_set2 = 8'h46; // 9
                7'h27: hid_to_set2 = 8'h45; // 0
                7'h28: hid_to_set2 = 8'h5A; // Enter
                7'h29: hid_to_set2 = 8'h76; // Escape
                7'h2A: hid_to_set2 = 8'h66; // Backspace
                7'h2B: hid_to_set2 = 8'h0D; // Tab
                7'h2C: hid_to_set2 = 8'h29; // Space
                7'h2D: hid_to_set2 = 8'h4E; // - _
                7'h2E: hid_to_set2 = 8'h55; // = +
                7'h2F: hid_to_set2 = 8'h54; // [ {
                7'h30: hid_to_set2 = 8'h5B; // ] }
                7'h31: hid_to_set2 = 8'h5D; // Backslash
                7'h33: hid_to_set2 = 8'h4C; // ; :
                7'h34: hid_to_set2 = 8'h52; // ' "
                7'h35: hid_to_set2 = 8'h0E; // ` ~
                7'h36: hid_to_set2 = 8'h41; // , <
                7'h37: hid_to_set2 = 8'h49; // . >
                7'h38: hid_to_set2 = 8'h4A; // / ?
                7'h39: hid_to_set2 = 8'h58; // Caps Lock
                7'h3A: hid_to_set2 = 8'h05; // F1
                7'h3B: hid_to_set2 = 8'h06; // F2
                7'h3C: hid_to_set2 = 8'h04; // F3
                7'h3D: hid_to_set2 = 8'h0C; // F4
                7'h3E: hid_to_set2 = 8'h03; // F5
                7'h3F: hid_to_set2 = 8'h0B; // F6
                7'h40: hid_to_set2 = 8'h83; // F7
                7'h41: hid_to_set2 = 8'h0A; // F8
                7'h42: hid_to_set2 = 8'h01; // F9
                7'h43: hid_to_set2 = 8'h09; // F10
                7'h44: hid_to_set2 = 8'h78; // F11
                7'h45: hid_to_set2 = 8'h07; // F12
                // Jornada matrix has keypad/navigation positions. Map the
                // navigation cluster to those same non-extended positions.
                7'h49: hid_to_set2 = 8'h70; // Insert / keypad 0
                7'h4A: hid_to_set2 = 8'h6C; // Home / keypad 7
                7'h4B: hid_to_set2 = 8'h7D; // Page Up / keypad 9
                7'h4C: hid_to_set2 = 8'h71; // Delete / keypad .
                7'h4D: hid_to_set2 = 8'h69; // End / keypad 1
                7'h4E: hid_to_set2 = 8'h7A; // Page Down / keypad 3
                7'h4F: hid_to_set2 = 8'h74; // Right / keypad 6
                7'h50: hid_to_set2 = 8'h6B; // Left / keypad 4
                7'h51: hid_to_set2 = 8'h72; // Down / keypad 2
                7'h52: hid_to_set2 = 8'h75; // Up / keypad 8
                7'h53: hid_to_set2 = 8'h77; // Num Lock
                7'h54: hid_to_set2 = 8'h4A; // Keypad /
                7'h55: hid_to_set2 = 8'h7C; // Keypad *
                7'h56: hid_to_set2 = 8'h7B; // Keypad -
                7'h57: hid_to_set2 = 8'h79; // Keypad +
                7'h58: hid_to_set2 = 8'h5A; // Keypad Enter
                7'h59: hid_to_set2 = 8'h69; // Keypad 1
                7'h5A: hid_to_set2 = 8'h72; // Keypad 2
                7'h5B: hid_to_set2 = 8'h7A; // Keypad 3
                7'h5C: hid_to_set2 = 8'h6B; // Keypad 4
                7'h5D: hid_to_set2 = 8'h73; // Keypad 5
                7'h5E: hid_to_set2 = 8'h74; // Keypad 6
                7'h5F: hid_to_set2 = 8'h6C; // Keypad 7
                7'h60: hid_to_set2 = 8'h75; // Keypad 8
                7'h61: hid_to_set2 = 8'h7D; // Keypad 9
                7'h62: hid_to_set2 = 8'h70; // Keypad 0
                7'h63: hid_to_set2 = 8'h71; // Keypad .
                // MiSTle Companion modifier aliases used by Next186 hid_pc.
                7'h68: hid_to_set2 = 8'h14; // Left Ctrl
                7'h69: hid_to_set2 = 8'h12; // Left Shift
                7'h6A: hid_to_set2 = 8'h11; // Left Alt
                7'h6B: hid_to_set2 = 8'h1F; // Left GUI (unmapped matrix)
                7'h6C: hid_to_set2 = 8'h14; // Right Ctrl
                7'h6D: hid_to_set2 = 8'h59; // Right Shift
                7'h6E: hid_to_set2 = 8'h11; // Right Alt
                7'h6F: hid_to_set2 = 8'h27; // Right GUI (unmapped matrix)
                default: ;
            endcase
        end
    endfunction

    function [7:0] set2_to_matrix;
        input [7:0] code;
        begin
            set2_to_matrix = 8'hFF;
            case (code)
                8'h58: set2_to_matrix = 8'd0;
                8'h14: set2_to_matrix = 8'd2;
                8'h76: set2_to_matrix = 8'd4;
                8'h73: set2_to_matrix = 8'd5;
                8'h05: set2_to_matrix = 8'd8;
                8'h06: set2_to_matrix = 8'd9;
                8'h04: set2_to_matrix = 8'd10;
                8'h0A: set2_to_matrix = 8'd11;
                8'h83: set2_to_matrix = 8'd12;
                8'h0B: set2_to_matrix = 8'd13;
                8'h0C: set2_to_matrix = 8'd14;
                8'h03: set2_to_matrix = 8'd15;
                8'h4A: set2_to_matrix = 8'd16;
                8'h52: set2_to_matrix = 8'd17;
                8'h5A: set2_to_matrix = 8'd18;
                8'h1A: set2_to_matrix = 8'd20;
                8'h22: set2_to_matrix = 8'd24;
                8'h21: set2_to_matrix = 8'd25;
                8'h2A: set2_to_matrix = 8'd26;
                8'h49: set2_to_matrix = 8'd27;
                8'h41: set2_to_matrix = 8'd28;
                8'h3A: set2_to_matrix = 8'd29;
                8'h32: set2_to_matrix = 8'd30;
                8'h31: set2_to_matrix = 8'd31;
                8'h72: set2_to_matrix = 8'd32;
                8'h74: set2_to_matrix = 8'd33;
                8'h7A: set2_to_matrix = 8'd34;
                8'h09: set2_to_matrix = 8'd40;
                8'h01: set2_to_matrix = 8'd42;
                8'h6B: set2_to_matrix = 8'd43;
                8'h77: set2_to_matrix = 8'd44;
                8'h7E: set2_to_matrix = 8'd45;
                8'h11: set2_to_matrix = 8'd46;
                8'h0E: set2_to_matrix = 8'd50;
                8'h7B: set2_to_matrix = 8'd56;
                8'h29: set2_to_matrix = 8'd58;
                8'h71: set2_to_matrix = 8'd59;
                8'h4C: set2_to_matrix = 8'd64;
                8'h5B: set2_to_matrix = 8'd65;
                8'h5D: set2_to_matrix = 8'd66;
                8'h1C: set2_to_matrix = 8'd68;
                8'h1B: set2_to_matrix = 8'd72;
                8'h23: set2_to_matrix = 8'd73;
                8'h2B: set2_to_matrix = 8'd74;
                8'h4B: set2_to_matrix = 8'd75;
                8'h42: set2_to_matrix = 8'd76;
                8'h3B: set2_to_matrix = 8'd77;
                8'h33: set2_to_matrix = 8'd78;
                8'h34: set2_to_matrix = 8'd79;
                8'h75: set2_to_matrix = 8'd80;
                8'h12: set2_to_matrix = 8'd89;
                8'h59: set2_to_matrix = 8'd82;
                8'h0D: set2_to_matrix = 8'd84;
                8'h6C: set2_to_matrix = 8'd90;
                8'h7D: set2_to_matrix = 8'd91;
                8'h69: set2_to_matrix = 8'd92;
                8'h78: set2_to_matrix = 8'd93;
                8'h79: set2_to_matrix = 8'd94;
                8'h7C: set2_to_matrix = 8'd95;
                8'h4D: set2_to_matrix = 8'd96;
                8'h54: set2_to_matrix = 8'd97;
                8'h66: set2_to_matrix = 8'd98;
                8'h15: set2_to_matrix = 8'd100;
                8'h1D: set2_to_matrix = 8'd104;
                8'h24: set2_to_matrix = 8'd105;
                8'h2D: set2_to_matrix = 8'd106;
                8'h44: set2_to_matrix = 8'd107;
                8'h43: set2_to_matrix = 8'd108;
                8'h3C: set2_to_matrix = 8'd109;
                8'h2C: set2_to_matrix = 8'd110;
                8'h35: set2_to_matrix = 8'd111;
                8'h45: set2_to_matrix = 8'd112;
                8'h4E: set2_to_matrix = 8'd113;
                8'h55: set2_to_matrix = 8'd114;
                8'h16: set2_to_matrix = 8'd116;
                8'h1E: set2_to_matrix = 8'd120;
                8'h26: set2_to_matrix = 8'd121;
                8'h25: set2_to_matrix = 8'd122;
                8'h46: set2_to_matrix = 8'd123;
                8'h3E: set2_to_matrix = 8'd124;
                8'h3D: set2_to_matrix = 8'd125;
                8'h2E: set2_to_matrix = 8'd126;
                8'h36: set2_to_matrix = 8'd127;
                8'h70: set2_to_matrix = 8'd49;
                default: ;
            endcase
        end
    endfunction

    always @(posedge clk or posedge reset) begin : companion_decode
        reg [7:0] matrix_index;
        reg [7:0] scan_code;
        if (reset) begin
            command <= 8'd0;
            matrix_keys <= 128'd0;
            key_activity <= 1'b0;
        end else begin
            key_activity <= 1'b0;
            if (data_strobe) begin
                if (data_start) begin
                    command <= data_in;
                end else if (command == 8'd1) begin
                    scan_code = hid_to_set2(data_in[6:0]);
                    matrix_index = set2_to_matrix(scan_code);
                    if (matrix_index != 8'hFF) begin
                        matrix_keys[matrix_index] <= !data_in[7];
                        key_activity <= 1'b1;
                    end
                end
            end
        end
    end

    always @* begin
        selected_column = 16'h0000;
        scan_selected = 1'b1;
        if (ptd_oe[1] && !ptd_o[1])
            selected_column = matrix_keys[0 +: 16];
        else if (ptd_oe[5] && !ptd_o[5])
            selected_column = matrix_keys[16 +: 16];
        else if (ptd_oe[7] && !ptd_o[7])
            selected_column = matrix_keys[32 +: 16];
        else if (pte_oe[0] && !pte_o[0])
            selected_column = matrix_keys[48 +: 16];
        else if (pte_oe[1] && !pte_o[1])
            selected_column = matrix_keys[64 +: 16];
        else if (pte_oe[3] && !pte_o[3])
            selected_column = matrix_keys[80 +: 16];
        else if (pte_oe[6] && !pte_o[6])
            selected_column = matrix_keys[96 +: 16];
        else if (pte_oe[7] && !pte_o[7])
            selected_column = matrix_keys[112 +: 16];
        else
            scan_selected = 1'b0;

        ptc_i = scan_selected ? ~selected_column[7:0] : 8'hFF;
        ptf_i = scan_selected ? ~selected_column[15:8] : 8'hFF;
    end
endmodule
