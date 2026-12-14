// PS/2 Set-2 keyboard receiver and HP Jornada 6xx matrix adapter.
//
// The HP Jornada 620LX keyboard is a scanned 8-column x 16-row matrix.
// SH7709 PFC drives one of PD1/PD5/PD7/PE0/PE1/PE3/PE6/PE7 low;
// the active-low matrix rows return on PTC[7:0] and PTF[7:0].
// This block turns a standard PS/2 keyboard into that electrical matrix
// model. It does not inject scan codes into an undocumented CPU register.
//
// PS/2 is receive-only here: keyboard commands/LEDs are not implemented.
// The keyboard must be configured for scan-code set 2 (the normal PS/2 set).
module jornada_ps2_keyboard (
    input  wire       clk,
    input  wire       reset,

    input  wire       ps2_clk,
    input  wire       ps2_data,

    input  wire [7:0] ptd_o,
    input  wire [7:0] ptd_oe,
    input  wire [7:0] pte_o,
    input  wire [7:0] pte_oe,

    output reg  [7:0] ptc_i,
    output reg  [7:0] ptf_i,

    output reg        key_activity,
    output reg        frame_error
);
    // Two-flop synchronizers followed by an 8-sample stability filter.
    reg [1:0] ps2_clk_sync;
    reg [1:0] ps2_data_sync;
    reg [7:0] ps2_clk_hist;
    reg [7:0] ps2_data_hist;
    reg       ps2_clk_f;
    reg       ps2_data_f;
    reg       ps2_clk_f_d;

    wire ps2_falling = ps2_clk_f_d && !ps2_clk_f;

    reg [3:0] bit_count;
    reg [7:0] rx_shift;
    reg       parity_acc;
    reg       parity_ok;
    reg       byte_valid;
    reg [7:0] byte_data;

    reg       break_pending;
    reg       extended_pending;
    reg [3:0] pause_drop;
    reg [127:0] matrix_keys;

    reg [15:0] selected_column;
    reg        scan_selected;

    // Translate common PS/2 Set-2 key codes into the 620LX matrix position
    // table (column*16 + row). Unsupported multimedia/Japanese-only keys
    // are ignored rather than mapped to an unrelated key.
    function [7:0] set2_to_matrix;
        input ext;
        input [7:0] code;
        begin
            set2_to_matrix = 8'hFF;
            if (ext) begin
                // The 620LX base matrix has no dedicated extended-key rows.
                // Keep E0 keys unassigned; do not alias arrows to keypad keys.
                set2_to_matrix = 8'hFF;
            end else begin
                case (code)
                    8'h58: set2_to_matrix = 8'd0;   // Caps Lock
                    8'h14: set2_to_matrix = 8'd2;   // Left Ctrl
                    8'h76: set2_to_matrix = 8'd4;   // Esc
                    8'h73: set2_to_matrix = 8'd5;   // Keypad 5
                    8'h05: set2_to_matrix = 8'd8;   // F1
                    8'h06: set2_to_matrix = 8'd9;   // F2
                    8'h04: set2_to_matrix = 8'd10;  // F3
                    8'h0A: set2_to_matrix = 8'd11;  // F8
                    8'h83: set2_to_matrix = 8'd12;  // F7
                    8'h0B: set2_to_matrix = 8'd13;  // F6
                    8'h0C: set2_to_matrix = 8'd14;  // F4
                    8'h03: set2_to_matrix = 8'd15;  // F5
                    8'h4A: set2_to_matrix = 8'd16;  // /
                    8'h52: set2_to_matrix = 8'd17;  // '
                    8'h5A: set2_to_matrix = 8'd18;  // Enter
                    8'h1A: set2_to_matrix = 8'd20;  // Z
                    8'h22: set2_to_matrix = 8'd24;  // X
                    8'h21: set2_to_matrix = 8'd25;  // C
                    8'h2A: set2_to_matrix = 8'd26;  // V
                    8'h49: set2_to_matrix = 8'd27;  // .
                    8'h41: set2_to_matrix = 8'd28;  // ,
                    8'h3A: set2_to_matrix = 8'd29;  // M
                    8'h32: set2_to_matrix = 8'd30;  // B
                    8'h31: set2_to_matrix = 8'd31;  // N
                    8'h72: set2_to_matrix = 8'd32;  // Keypad 2
                    8'h74: set2_to_matrix = 8'd33;  // Keypad 6
                    8'h7A: set2_to_matrix = 8'd34;  // Keypad 3
                    8'h09: set2_to_matrix = 8'd40;  // F10
                    8'h01: set2_to_matrix = 8'd42;  // F9
                    8'h6B: set2_to_matrix = 8'd43;  // Keypad 4
                    8'h77: set2_to_matrix = 8'd44;  // Num Lock
                    8'h7E: set2_to_matrix = 8'd45;  // Scroll Lock
                    8'h11: set2_to_matrix = 8'd46;  // Left Alt
                    8'h0E: set2_to_matrix = 8'd50;  // Grave
                    8'h7B: set2_to_matrix = 8'd56;  // Keypad -
                    8'h29: set2_to_matrix = 8'd58;  // Space
                    8'h71: set2_to_matrix = 8'd59;  // Keypad .
                    8'h4C: set2_to_matrix = 8'd64;  // ;
                    8'h5B: set2_to_matrix = 8'd65;  // ]
                    8'h5D: set2_to_matrix = 8'd66;  // Backslash
                    8'h1C: set2_to_matrix = 8'd68;  // A
                    8'h1B: set2_to_matrix = 8'd72;  // S
                    8'h23: set2_to_matrix = 8'd73;  // D
                    8'h2B: set2_to_matrix = 8'd74;  // F
                    8'h4B: set2_to_matrix = 8'd75;  // L
                    8'h42: set2_to_matrix = 8'd76;  // K
                    8'h3B: set2_to_matrix = 8'd77;  // J
                    8'h34: set2_to_matrix = 8'd78;  // G
                    8'h33: set2_to_matrix = 8'd79;  // H
                    8'h75: set2_to_matrix = 8'd80;  // Keypad 8
                    8'h12: set2_to_matrix = 8'd89;  // Left Shift
                    8'h59: set2_to_matrix = 8'd82;  // Right Shift
                    8'h0D: set2_to_matrix = 8'd84;  // Tab
                    8'h6C: set2_to_matrix = 8'd90;  // Keypad 7
                    8'h7D: set2_to_matrix = 8'd91;  // Keypad 9
                    8'h69: set2_to_matrix = 8'd92;  // Keypad 1
                    8'h78: set2_to_matrix = 8'd93;  // F11
                    8'h79: set2_to_matrix = 8'd94;  // Keypad +
                    8'h7C: set2_to_matrix = 8'd95;  // Keypad *
                    8'h4D: set2_to_matrix = 8'd96;  // P
                    8'h54: set2_to_matrix = 8'd97;  // [
                    8'h66: set2_to_matrix = 8'd98;  // Backspace
                    8'h15: set2_to_matrix = 8'd100; // Q
                    8'h1D: set2_to_matrix = 8'd104; // W
                    8'h24: set2_to_matrix = 8'd105; // E
                    8'h2D: set2_to_matrix = 8'd106; // R
                    8'h44: set2_to_matrix = 8'd107; // O
                    8'h43: set2_to_matrix = 8'd108; // I
                    8'h3C: set2_to_matrix = 8'd109; // U
                    8'h2C: set2_to_matrix = 8'd110; // T
                    8'h35: set2_to_matrix = 8'd111; // Y
                    8'h45: set2_to_matrix = 8'd112; // 0
                    8'h4E: set2_to_matrix = 8'd113; // -
                    8'h55: set2_to_matrix = 8'd114; // =
                    8'h16: set2_to_matrix = 8'd116; // 1
                    8'h1E: set2_to_matrix = 8'd120; // 2
                    8'h26: set2_to_matrix = 8'd121; // 3
                    8'h25: set2_to_matrix = 8'd122; // 4
                    8'h46: set2_to_matrix = 8'd123; // 9
                    8'h3E: set2_to_matrix = 8'd124; // 8
                    8'h3D: set2_to_matrix = 8'd125; // 7
                    8'h2E: set2_to_matrix = 8'd126; // 5
                    8'h36: set2_to_matrix = 8'd127; // 6
                    8'h70: set2_to_matrix = 8'd49;  // Keypad 0
                    default: ;
                endcase
            end
        end
    endfunction

    // Clock/data synchronizer and digital noise filter.
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            ps2_clk_sync <= 2'b11;
            ps2_data_sync <= 2'b11;
            ps2_clk_hist <= 8'hFF;
            ps2_data_hist <= 8'hFF;
            ps2_clk_f <= 1'b1;
            ps2_data_f <= 1'b1;
            ps2_clk_f_d <= 1'b1;
        end else begin
            ps2_clk_sync <= {ps2_clk_sync[0], ps2_clk};
            ps2_data_sync <= {ps2_data_sync[0], ps2_data};
            ps2_clk_hist <= {ps2_clk_hist[6:0], ps2_clk_sync[1]};
            ps2_data_hist <= {ps2_data_hist[6:0], ps2_data_sync[1]};
            if (&ps2_clk_hist) ps2_clk_f <= 1'b1;
            else if (~|ps2_clk_hist) ps2_clk_f <= 1'b0;
            if (&ps2_data_hist) ps2_data_f <= 1'b1;
            else if (~|ps2_data_hist) ps2_data_f <= 1'b0;
            ps2_clk_f_d <= ps2_clk_f;
        end
    end

    // Receive one 11-bit PS/2 frame: start, 8 data (LSB first), odd parity,
    // stop. A malformed frame is discarded and signalled for diagnostics.
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            bit_count <= 4'd0;
            rx_shift <= 8'd0;
            parity_acc <= 1'b0;
            parity_ok <= 1'b0;
            byte_valid <= 1'b0;
            byte_data <= 8'd0;
            frame_error <= 1'b0;
        end else begin
            byte_valid <= 1'b0;
            frame_error <= 1'b0;
            if (ps2_falling) begin
                case (bit_count)
                    4'd0: begin
                        if (!ps2_data_f) begin
                            bit_count <= 4'd1;
                            rx_shift <= 8'd0;
                            parity_acc <= 1'b0;
                            parity_ok <= 1'b0;
                        end else begin
                            frame_error <= 1'b1;
                        end
                    end
                    4'd1, 4'd2, 4'd3, 4'd4,
                    4'd5, 4'd6, 4'd7, 4'd8: begin
                        rx_shift[bit_count - 1'b1] <= ps2_data_f;
                        parity_acc <= parity_acc ^ ps2_data_f;
                        bit_count <= bit_count + 1'b1;
                    end
                    4'd9: begin
                        parity_ok <= (parity_acc ^ ps2_data_f);
                        bit_count <= 4'd10;
                    end
                    4'd10: begin
                        if (ps2_data_f && parity_ok) begin
                            byte_data <= rx_shift;
                            byte_valid <= 1'b1;
                        end else begin
                            frame_error <= 1'b1;
                        end
                        bit_count <= 4'd0;
                    end
                    default: bit_count <= 4'd0;
                endcase
            end
        end
    end

    // Decode Set-2 make/break prefixes and maintain the 128-bit matrix state.
    always @(posedge clk or posedge reset) begin : keyboard_decode
        reg [7:0] matrix_index;
        if (reset) begin
            break_pending <= 1'b0;
            extended_pending <= 1'b0;
            pause_drop <= 4'd0;
            matrix_keys <= 128'd0;
            key_activity <= 1'b0;
        end else begin
            key_activity <= 1'b0;
            if (byte_valid) begin
                if (pause_drop != 0) begin
                    pause_drop <= pause_drop - 1'b1;
                end else if (byte_data == 8'hE1) begin
                    pause_drop <= 4'd7;
                    break_pending <= 1'b0;
                    extended_pending <= 1'b0;
                end else if (byte_data == 8'hE0) begin
                    extended_pending <= 1'b1;
                end else if (byte_data == 8'hF0) begin
                    break_pending <= 1'b1;
                end else begin
                    matrix_index = set2_to_matrix(extended_pending, byte_data);
                    if (matrix_index != 8'hFF) begin
                        matrix_keys[matrix_index] <= !break_pending;
                        key_activity <= 1'b1;
                    end
                    break_pending <= 1'b0;
                    extended_pending <= 1'b0;
                end
            end
        end
    end

    // Select the matrix column driven low by the SH7709 PFC scan routine.
    always @* begin
        selected_column = 16'h0000;
        scan_selected = 1'b1;
        if (ptd_oe[1] && !ptd_o[1])
            selected_column = matrix_keys[0  +: 16]; // PTD1
        else if (ptd_oe[5] && !ptd_o[5])
            selected_column = matrix_keys[16 +: 16]; // PTD5
        else if (ptd_oe[7] && !ptd_o[7])
            selected_column = matrix_keys[32 +: 16]; // PTD7
        else if (pte_oe[0] && !pte_o[0])
            selected_column = matrix_keys[48 +: 16]; // PTE0
        else if (pte_oe[1] && !pte_o[1])
            selected_column = matrix_keys[64 +: 16]; // PTE1
        else if (pte_oe[3] && !pte_o[3])
            selected_column = matrix_keys[80 +: 16]; // PTE3
        else if (pte_oe[6] && !pte_o[6])
            selected_column = matrix_keys[96 +: 16]; // PTE6
        else if (pte_oe[7] && !pte_o[7])
            selected_column = matrix_keys[112 +: 16]; // PTE7
        else
            scan_selected = 1'b0;

        ptc_i = scan_selected ? ~selected_column[7:0] : 8'hFF;
        ptf_i = scan_selected ? ~selected_column[15:8] : 8'hFF;
    end
endmodule
