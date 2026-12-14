`timescale 1ns/1ps
module tb_companion_spi_to_jornada;
    reg clk = 1'b0;
    always #5 clk = ~clk;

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
        .clk(clk), .reset(reset),
        .spi_io_ss(spi_ss), .spi_io_clk(spi_sck),
        .spi_io_din(spi_mosi), .spi_io_dout(spi_miso),
        .mcu_sys_strobe(sys_strobe), .mcu_hid_strobe(hid_strobe),
        .mcu_osd_strobe(osd_strobe), .mcu_sdc_strobe(sdc_strobe),
        .mcu_start(spi_start),
        .mcu_sys_din(8'h00), .mcu_hid_din(8'h00),
        .mcu_osd_din(8'h00), .mcu_sdc_din(8'h00),
        .mcu_dout(spi_dout), .spi_activity(spi_activity)
    );

    reg [7:0] ptd_o = 8'hFF;
    reg [7:0] ptd_oe = 8'h00;
    reg [7:0] pte_o = 8'hFF;
    reg [7:0] pte_oe = 8'h00;
    wire [7:0] ptc_hid_i, ptf_hid_i;
    wire key_activity;

    jornada_companion_keyboard u_keyboard (
        .clk(clk), .reset(reset),
        .data_strobe(hid_strobe), .data_start(spi_start),
        .data_in(spi_dout),
        .ptd_o(ptd_o), .ptd_oe(ptd_oe),
        .pte_o(pte_o), .pte_oe(pte_oe),
        .ptc_i(ptc_hid_i), .ptf_i(ptf_hid_i),
        .key_activity(key_activity)
    );

    integer timeout_count;
    integer hid_capture_count = 0;
    integer hid_checked_count = 0;
    reg [7:0] hid_capture_data [0:15];
    reg       hid_capture_start [0:15];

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

    // Companion SPI mode 1: the FPGA samples on SCK falling edges.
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
                @(posedge clk); #1;
                timeout_count = timeout_count + 1;
            end
            if (hid_capture_count <= captured_index)
                $fatal(1, "Timed out waiting for HID byte %02h", expected_data);
            if (hid_capture_start[captured_index] !== expected_start)
                $fatal(1, "Companion start flag expected %b got %b",
                       expected_start, hid_capture_start[captured_index]);
            if (hid_capture_data[captured_index] !== expected_data)
                $fatal(1, "Companion HID byte expected %02h got %02h",
                       expected_data, hid_capture_data[captured_index]);
            hid_checked_count = hid_checked_count + 1;
        end
    endtask

    task send_hid_key;
        input [7:0] hid_code;
        begin
            begin_transaction();
            send_spi_byte(8'd1); // HID target
            repeat (6) @(negedge clk);
            send_spi_byte(8'd1); // keyboard command
            expect_hid_byte(1'b1, 8'd1);
            send_spi_byte(hid_code);
            expect_hid_byte(1'b0, hid_code);
            end_transaction();
        end
    endtask

    initial begin
        repeat (10) @(negedge clk);
        reset = 1'b0;
        repeat (10) @(negedge clk);

        // USB HID A make through real Companion SPI framing -> matrix.
        send_hid_key(8'h04);
        pte_oe = 8'h02; // Jornada matrix column 4
        pte_o = 8'hFD;
        repeat (3) @(posedge clk);
        if (ptc_hid_i[4] !== 1'b0)
            $fatal(1, "Companion A make did not close Jornada matrix contact");

        // Key release is a distinct HID event and must reopen the contact.
        send_hid_key(8'h84);
        repeat (3) @(posedge clk);
        if (ptc_hid_i[4] !== 1'b1)
            $fatal(1, "Companion A release did not reopen Jornada matrix contact");

        // A second key in another matrix row verifies the mapping is not stuck.
        send_hid_key(8'h05); // B make
        pte_oe = 8'h02;
        pte_o = 8'hFD;
        repeat (3) @(posedge clk);
        if (ptc_hid_i[5] !== 1'b0)
            $fatal(1, "Companion B make did not close the expected matrix contact");
        send_hid_key(8'h85); // B release
        repeat (3) @(posedge clk);
        if (ptc_hid_i[5] !== 1'b1)
            $fatal(1, "Companion B release did not reopen the expected matrix contact");

        if (!key_activity)
            $fatal(1, "keyboard activity indicator should be asserted after HID events");

        $display("PASS: RP2040 Companion keyboard-only SPI -> Jornada matrix make/release path");
        $finish;
    end

    initial begin
        #2_000_000;
        $fatal(1, "timeout waiting for Companion keyboard integration test");
    end
endmodule
