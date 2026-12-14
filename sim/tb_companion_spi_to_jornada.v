`timescale 1ns/1ps
module tb_companion_spi_to_jornada;
    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg video_clk = 1'b0;
    always #7 video_clk = ~video_clk;

    reg reset = 1'b1;
    reg spi_ss = 1'b1;
    reg spi_sck = 1'b0;
    reg spi_mosi = 1'b0;
    wire spi_miso;
    wire sys_strobe, hid_strobe, osd_strobe, sdc_strobe;
    wire spi_start;
    wire spi_activity;
    wire [7:0] spi_dout;

    mcu_spi u_spi (
        .clk(clk),
        .reset(reset),
        .spi_io_ss(spi_ss),
        .spi_io_clk(spi_sck),
        .spi_io_din(spi_mosi),
        .spi_io_dout(spi_miso),
        .mcu_sys_strobe(sys_strobe),
        .mcu_hid_strobe(hid_strobe),
        .mcu_osd_strobe(osd_strobe),
        .mcu_sdc_strobe(sdc_strobe),
        .mcu_start(spi_start),
        .mcu_sys_din(8'h00),
        .mcu_hid_din(8'h00),
        .mcu_osd_din(8'h00),
        .mcu_sdc_din(8'h00),
        .mcu_dout(spi_dout),
        .spi_activity(spi_activity)
    );

    reg [7:0] ptd_o = 8'hFF;
    reg [7:0] ptd_oe = 8'h00;
    reg [7:0] pte_o = 8'hFF;
    reg [7:0] pte_oe = 8'h00;
    wire [7:0] ptc_hid_i, ptf_hid_i;
    wire key_activity;

    jornada_companion_keyboard u_keyboard (
        .clk(clk),
        .reset(reset),
        .data_strobe(hid_strobe),
        .data_start(spi_start),
        .data_in(spi_dout),
        .ptd_o(ptd_o),
        .ptd_oe(ptd_oe),
        .pte_o(pte_o),
        .pte_oe(pte_oe),
        .ptc_i(ptc_hid_i),
        .ptf_i(ptf_hid_i),
        .key_activity(key_activity)
    );

    wire mouse_event;
    wire [2:0] mouse_buttons;
    wire signed [8:0] mouse_dx, mouse_dy;
    jornada_companion_mouse u_mouse (
        .clk(clk),
        .reset(reset),
        .data_strobe(hid_strobe),
        .data_start(spi_start),
        .data_in(spi_dout),
        .event_strobe(mouse_event),
        .buttons(mouse_buttons),
        .dx(mouse_dx),
        .dy(mouse_dy)
    );

    wire [9:0] pen_x;
    wire [7:0] pen_y;
    wire pen_down;
    jornada_mouse_touch u_touch (
        .clk(clk),
        .reset(reset),
        .event_strobe(mouse_event),
        .buttons(mouse_buttons),
        .dx(mouse_dx),
        .dy(mouse_dy),
        .pen_x(pen_x),
        .pen_y(pen_y),
        .pen_down(pen_down)
    );

    reg pen_update_q;
    always @(posedge clk or posedge reset) begin
        if (reset) pen_update_q <= 1'b0;
        else pen_update_q <= mouse_event;
    end

    wire [9:0] video_x;
    wire [7:0] video_y;
    wire video_down;
    jornada_pen_video_cdc u_pen_cdc (
        .clk_source(clk),
        .clk_video(video_clk),
        .reset(reset),
        .source_update(pen_update_q),
        .source_x(pen_x),
        .source_y(pen_y),
        .source_down(pen_down),
        .video_x(video_x),
        .video_y(video_y),
        .video_down(video_down)
    );

    integer bit_index;
    integer timeout_count;

    // Capture every one-cycle HID strobe independently of the stimulus
    // tasks. The serial sender may finish a byte before the synchronous
    // SPI-to-system-clock synchronizer emits its pulse; checking the live
    // strobe only after send_spi_byte() can therefore miss a valid byte.
    integer hid_capture_count = 0;
    reg [7:0] hid_capture_data [0:15];
    reg       hid_capture_start [0:15];
    integer hid_checked_count = 0;

    always @(posedge clk) begin
        if (reset) begin
            hid_capture_count <= 0;
        end else if (hid_strobe) begin
            if (hid_capture_count < 16) begin
                hid_capture_data[hid_capture_count] <= spi_dout;
                hid_capture_start[hid_capture_count] <= spi_start;
            end
            hid_capture_count <= hid_capture_count + 1;
        end
    end


    // Companion SPI is mode 1: FPGA samples host data on SCK falling edge.
    task send_spi_byte;
        input [7:0] value;
        integer bitno;
        begin
            for (bitno = 7; bitno >= 0; bitno = bitno - 1) begin
                spi_mosi = value[bitno];
                repeat (3) @(negedge clk);
                spi_sck = 1'b1;
                repeat (3) @(negedge clk);
                spi_sck = 1'b0;
                // Keep MOSI stable after the sampling edge. Without this
                // half-period the next loop iteration changes MOSI in the
                // same simulation time slot as the DUT's negedge capture.
                repeat (3) @(negedge clk);
            end
        end
    endtask

    task begin_transaction;
        begin
            spi_ss = 1'b1;
            repeat (6) @(negedge clk);
            spi_ss = 1'b0;
            repeat (3) @(negedge clk);
        end
    endtask

    task end_transaction;
        begin
            spi_ss = 1'b1;
            spi_sck = 1'b0;
            repeat (8) @(negedge clk);
        end
    endtask

    task expect_hid_byte;
        input expected_start;
        input [7:0] expected_data;
        integer captured_index;
        begin
            captured_index = hid_checked_count;
            timeout_count = 0;
            while ((hid_capture_count <= captured_index) && (timeout_count < 100)) begin
                @(posedge clk);
                #1;
                timeout_count = timeout_count + 1;
            end
            if (hid_capture_count <= captured_index)
                $fatal(1, "Timed out waiting for captured HID byte %02h (captured=%0d checked=%0d)",
                       expected_data, hid_capture_count, hid_checked_count);
            if (hid_capture_start[captured_index] !== expected_start)
                $fatal(1, "Companion start flag expected %b got %b",
                       expected_start, hid_capture_start[captured_index]);
            if (hid_capture_data[captured_index] !== expected_data)
                $fatal(1, "Companion HID byte expected %02h got %02h",
                       expected_data, hid_capture_data[captured_index]);
            hid_checked_count = hid_checked_count + 1;
        end
    endtask

    task wait_for_mouse_update;
        begin
            timeout_count = 0;
            while (timeout_count < 100) begin
                @(posedge clk);
                #1;
                if (pen_x == 10'd330 && pen_y == 8'd124) begin
                    timeout_count = 100;
                end else begin
                    timeout_count = timeout_count + 1;
                end
            end
            if (pen_x !== 10'd330 || pen_y !== 8'd124)
                $fatal(1, "Mouse delta not applied, pen=(%0d,%0d)", pen_x, pen_y);
        end
    endtask

    initial begin
        repeat (10) @(negedge clk);
        reset = 1'b0;
        repeat (10) @(negedge clk);

        // USB HID keyboard A make arrives through actual Companion SPI framing.
        begin_transaction();
        send_spi_byte(8'd1); // HID target
        repeat (6) @(negedge clk);
        send_spi_byte(8'd1); // Keyboard command
        expect_hid_byte(1'b1, 8'd1);
        send_spi_byte(8'h04); // A make
        expect_hid_byte(1'b0, 8'h04);
        end_transaction();

        pte_oe = 8'h02; // Jornada matrix column 4
        pte_o = 8'hFD;
        repeat (3) @(posedge clk);
        if (ptc_hid_i[4] !== 1'b0)
            $fatal(1, "SPI keyboard A did not close Jornada matrix contact");

        // USB HID mouse report: left button, +10 X, +4 Y.
        begin_transaction();
        send_spi_byte(8'd1); // HID target
        repeat (6) @(negedge clk);
        send_spi_byte(8'd2); // Mouse command
        expect_hid_byte(1'b1, 8'd2);
        send_spi_byte(8'h01);
        expect_hid_byte(1'b0, 8'h01);
        send_spi_byte(8'd10);
        expect_hid_byte(1'b0, 8'd10);
        send_spi_byte(8'd4);
        expect_hid_byte(1'b0, 8'd4);
        end_transaction();

        wait_for_mouse_update();
        if (!pen_down || mouse_buttons[0] !== 1'b1)
            $fatal(1, "Companion left button did not assert Jornada pen-down");

        timeout_count = 0;
        while (timeout_count < 100) begin
            @(posedge video_clk);
            #1;
            if (video_x === 10'd330 && video_y === 8'd124 && video_down === 1'b1)
                timeout_count = 100;
            else
                timeout_count = timeout_count + 1;
        end
        if (video_x !== 10'd330 || video_y !== 8'd124 || video_down !== 1'b1)
            $fatal(1, "Pen CDC transfer failed: (%0d,%0d), down=%b", video_x, video_y, video_down);

        // Release the mouse button without moving the pointer.
        begin_transaction();
        send_spi_byte(8'd1);
        repeat (6) @(negedge clk);
        send_spi_byte(8'd2);
        expect_hid_byte(1'b1, 8'd2);
        send_spi_byte(8'h00);
        expect_hid_byte(1'b0, 8'h00);
        send_spi_byte(8'd0);
        expect_hid_byte(1'b0, 8'd0);
        send_spi_byte(8'd0);
        expect_hid_byte(1'b0, 8'd0);
        end_transaction();

        timeout_count = 0;
        while (timeout_count < 100) begin
            @(posedge clk);
            #1;
            if (!pen_down) timeout_count = 100;
            else timeout_count = timeout_count + 1;
        end
        if (pen_down !== 1'b0)
            $fatal(1, "Companion mouse release did not clear pen-down");

        $display("PASS: Companion SPI -> Jornada keyboard matrix, mouse touch and HDMI coordinate CDC");
        $finish;
    end

    initial begin
        #2_000_000;
        $fatal(1, "timeout waiting for Companion SPI/Jornada integration test");
    end
endmodule
