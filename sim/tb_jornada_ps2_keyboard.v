`timescale 1ns/1ps
module tb_jornada_ps2_keyboard;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset = 1'b1;
    reg ps2_clk = 1'b1;
    reg ps2_data = 1'b1;

    reg [7:0] ptd_o = 8'hFF;
    reg [7:0] ptd_oe = 8'h00;
    reg [7:0] pte_o = 8'hFF;
    reg [7:0] pte_oe = 8'h00;

    wire [7:0] ptc_i;
    wire [7:0] ptf_i;
    wire key_activity;
    wire frame_error;

    integer error_count = 0;
    integer activity_count = 0;

    jornada_ps2_keyboard dut (
        .clk(clk),
        .reset(reset),
        .ps2_clk(ps2_clk),
        .ps2_data(ps2_data),
        .ptd_o(ptd_o),
        .ptd_oe(ptd_oe),
        .pte_o(pte_o),
        .pte_oe(pte_oe),
        .ptc_i(ptc_i),
        .ptf_i(ptf_i),
        .key_activity(key_activity),
        .frame_error(frame_error)
    );

    always @(posedge clk) begin
        if (frame_error) error_count <= error_count + 1;
        if (key_activity) activity_count <= activity_count + 1;
    end

    task ps2_clock_bit;
        input bit_value;
        begin
            ps2_data = bit_value;
            repeat (40) @(posedge clk);
            ps2_clk = 1'b0;
            repeat (40) @(posedge clk);
            ps2_clk = 1'b1;
            repeat (40) @(posedge clk);
        end
    endtask

    task send_ps2_byte;
        input [7:0] value;
        input bad_parity;
        integer i;
        reg parity;
        begin
            parity = ~(^value); // odd parity
            if (bad_parity) parity = ~parity;
            ps2_clock_bit(1'b0); // start
            for (i = 0; i < 8; i = i + 1)
                ps2_clock_bit(value[i]);
            ps2_clock_bit(parity);
            ps2_clock_bit(1'b1); // stop
            ps2_data = 1'b1;
            repeat (40) @(posedge clk);
        end
    endtask

    task select_column0;
        begin
            ptd_oe = 8'h02;
            ptd_o = 8'hFD; // PTD1 low: column 0
            pte_oe = 8'h00;
            repeat (3) @(posedge clk);
        end
    endtask

    task select_column1;
        begin
            ptd_oe = 8'h20;
            ptd_o = 8'hDF; // PTD5 low: column 1
            pte_oe = 8'h00;
            repeat (3) @(posedge clk);
        end
    endtask

    task select_column2;
        begin
            ptd_oe = 8'h80;
            ptd_o = 8'h7F; // PTD7 low: column 2
            pte_oe = 8'h00;
            repeat (3) @(posedge clk);
        end
    endtask

    task select_column4;
        begin
            ptd_oe = 8'h00;
            pte_oe = 8'h02;
            pte_o = 8'hFD; // PTE1 low: column 4
            repeat (3) @(posedge clk);
        end
    endtask

    task select_column5;
        begin
            ptd_oe = 8'h00;
            pte_oe = 8'h08;
            pte_o = 8'hF7; // PTE3 low: column 5
            repeat (3) @(posedge clk);
        end
    endtask

    task select_column3;
        begin
            ptd_oe = 8'h00;
            pte_oe = 8'h01;
            pte_o = 8'hFE; // PTE0 low: column 3
            repeat (3) @(posedge clk);
        end
    endtask

    initial begin
        repeat (8) @(posedge clk);
        reset = 1'b0;
        repeat (20) @(posedge clk);

        // A is matrix scan position 68 = column 4, row 4 (PTC bit 4).
        select_column4();
        if (ptc_i !== 8'hFF)
            $fatal(1, "matrix should be released before key press: PTC=%h", ptc_i);

        send_ps2_byte(8'h1C, 1'b0); // A make
        repeat (20) @(posedge clk);
        if (ptc_i[4] !== 1'b0)
            $fatal(1, "A make did not pull PTC row 4 low: PTC=%h", ptc_i);
        if (activity_count < 1)
            $fatal(1, "key_activity did not pulse for A make");

        send_ps2_byte(8'hF0, 1'b0); // break prefix
        send_ps2_byte(8'h1C, 1'b0); // A break
        repeat (20) @(posedge clk);
        if (ptc_i[4] !== 1'b1)
            $fatal(1, "A break did not release PTC row 4: PTC=%h", ptc_i);

        // Keypad 5 is matrix position 5 = column 0, row 5 (PTC bit 5).
        select_column0();
        send_ps2_byte(8'h73, 1'b0); // Keypad 5 make
        repeat (20) @(posedge clk);
        if (ptc_i[5] !== 1'b0)
            $fatal(1, "Keypad 5 make did not pull PTC row 5 low: PTC=%h", ptc_i);
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h73, 1'b0);
        repeat (20) @(posedge clk);
        if (ptc_i[5] !== 1'b1)
            $fatal(1, "Keypad 5 break did not release PTC row 5: PTC=%h", ptc_i);

        // Space is matrix position 58 = column 3, row 10 (PTF bit 2).
        select_column3();
        send_ps2_byte(8'h29, 1'b0); // Space make
        repeat (20) @(posedge clk);
        if (ptf_i[2] !== 1'b0)
            $fatal(1, "Space make did not pull PTF row 2 low: PTF=%h", ptf_i);
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h29, 1'b0);
        repeat (20) @(posedge clk);
        if (ptf_i[2] !== 1'b1)
            $fatal(1, "Space break did not release PTF row 2: PTF=%h", ptf_i);

        // Two keys in different columns remain down independently.
        select_column4();
        send_ps2_byte(8'h1C, 1'b0); // A make: column 4, row 4
        select_column1();
        send_ps2_byte(8'h1A, 1'b0); // Z make: column 1, row 4
        select_column4();
        if (ptc_i[4] !== 1'b0)
            $fatal(1, "A was lost while scanning another key column");
        select_column1();
        if (ptc_i[4] !== 1'b0)
            $fatal(1, "Z make did not remain set in its own column");
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h1C, 1'b0); // release A only
        select_column4();
        if (ptc_i[4] !== 1'b1)
            $fatal(1, "A break did not release only A");
        select_column1();
        if (ptc_i[4] !== 1'b0)
            $fatal(1, "releasing A incorrectly released Z");
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h1A, 1'b0); // release Z
        if (ptc_i[4] !== 1'b0)
            $fatal(1, "Z changed before its column was reselected");
        repeat (3) @(posedge clk);
        if (ptc_i[4] !== 1'b1)
            $fatal(1, "Z break did not release Z");

        // E0 + Up is intentionally ignored, not aliased to keypad 8 (0x75).
        send_ps2_byte(8'hE0, 1'b0);
        send_ps2_byte(8'h75, 1'b0);
        select_column5();
        if (ptc_i[0] !== 1'b1)
            $fatal(1, "extended Up was incorrectly mapped to keypad 8");

        // Suppress the full seven-byte Set-2 Pause sequence after E1.
        send_ps2_byte(8'hE1, 1'b0);
        send_ps2_byte(8'h14, 1'b0);
        send_ps2_byte(8'h77, 1'b0);
        send_ps2_byte(8'hE1, 1'b0);
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h14, 1'b0);
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h77, 1'b0);
        select_column0();
        if (ptc_i[2] !== 1'b1)
            $fatal(1, "Pause sequence created a Left Ctrl key press");
        select_column2();
        if (ptf_i[4] !== 1'b1)
            $fatal(1, "Pause sequence created a Num Lock key press");

        // A bad parity frame must not create a key press.
        select_column4();
        send_ps2_byte(8'h1C, 1'b1);
        repeat (20) @(posedge clk);
        if (ptc_i[4] !== 1'b1)
            $fatal(1, "bad parity frame changed matrix state: PTC=%h", ptc_i);
        if (error_count < 1)
            $fatal(1, "bad parity frame was not reported");

        $display("PASS: PS/2 Set-2 framing, make/break, rollover, E0/E1 handling and 620LX matrix scan");
        $finish;
    end

    initial begin
        #20_000_000;
        $fatal(1, "timeout waiting for PS/2 test");
    end
endmodule
