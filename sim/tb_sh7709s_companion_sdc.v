`timescale 1ns/1ps
module tb_sh7709s_companion_sdc;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset = 1'b1;
    reg cen = 1'b1;
    reg reg_stb = 1'b0;
    reg reg_we = 1'b0;
    reg [1:0] reg_size = 2'd0;
    reg [7:0] reg_addr = 8'd0;
    reg [31:0] reg_wdata = 32'd0;
    wire [31:0] reg_rdata;

    reg spi_cs_n = 1'b1;
    reg spi_strobe = 1'b0;
    reg spi_start = 1'b0;
    reg [7:0] spi_data = 8'd0;
    wire [7:0] spi_response;
    wire spi_irq_n;

    sh7709s_companion_sdc dut (
        .i_CLK(clk), .i_RESET(reset), .i_CEN(cen),
        .i_REG_STB(reg_stb), .i_REG_WE(reg_we),
        .i_REG_SIZE(reg_size), .i_REG_ADDR(reg_addr),
        .i_REG_WDATA(reg_wdata), .o_REG_RDATA(reg_rdata),
        .i_SPI_CS_N(spi_cs_n), .i_SPI_STROBE(spi_strobe),
        .i_SPI_START(spi_start), .i_SPI_DATA(spi_data),
        .o_SPI_DATA(spi_response), .o_SPI_IRQ_N(spi_irq_n)
    );

    task bus_write;
        input [7:0] address;
        input [1:0] size;
        input [31:0] value;
        begin
            @(negedge clk);
            reg_addr = address;
            reg_size = size;
            reg_wdata = value;
            reg_we = 1'b1;
            reg_stb = 1'b1;
            @(posedge clk); #1;
            @(negedge clk);
            reg_stb = 1'b0;
            reg_we = 1'b0;
            reg_wdata = 32'd0;
        end
    endtask

    task bus_read;
        input [7:0] address;
        input [1:0] size;
        output [31:0] value;
        begin
            @(negedge clk);
            reg_addr = address;
            reg_size = size;
            reg_we = 1'b0;
            reg_stb = 1'b1;
            @(posedge clk); #1;
            value = reg_rdata;
            @(negedge clk);
            reg_stb = 1'b0;
        end
    endtask

    task spi_send;
        input start;
        input [7:0] value;
        output [7:0] response;
        begin
            @(negedge clk);
            spi_strobe = 1'b1;
            spi_start = start;
            spi_data = value;
            @(posedge clk); #1;
            response = spi_response;
            @(negedge clk);
            spi_strobe = 1'b0;
            spi_start = 1'b0;
        end
    endtask

    reg [31:0] value;
    reg [7:0] response;
    integer i;
    reg [7:0] expected_byte;

    initial begin
        repeat (4) @(posedge clk);
        @(negedge clk); reset = 1'b0;

        // Program a 32-bit sector LBA = 0x78563412.
        bus_write(8'h08, 2'd0, 32'h00000012);
        bus_write(8'h0C, 2'd0, 32'h00000034);
        bus_write(8'h10, 2'd0, 32'h00000056);
        bus_write(8'h14, 2'd0, 32'h00000078);
        bus_write(8'h18, 2'd0, 32'h00000001);

        // Ask the Companion to read one sector. IRQ is active low until the
        // host has polled the request and returned the sector payload.
        bus_write(8'h00, 2'd0, 32'h00000001);
        bus_read(8'h00, 2'd0, value);
        if (!value[0] || !value[4] || value[3])
            $fatal(1, "read request status incorrect: %08h", value);
        if (spi_irq_n !== 1'b0)
            $fatal(1, "SDC IRQ was not asserted for a pending request");

        // Companion SDC_STATUS (0x01), followed by the request tuple.
        spi_cs_n = 1'b0;
        spi_send(1'b1, 8'h01, response);
        if (response !== 8'h80) $fatal(1, "SDC_STATUS command response %02h", response);
        spi_send(1'b0, 8'h00, response);
        if (response !== 8'h01) $fatal(1, "SDC request flags %02h (expected read/drive-A)", response);
        spi_send(1'b0, 8'h00, response);
        if (response !== 8'h78) $fatal(1, "LBA[31:24] %02h", response);
        spi_send(1'b0, 8'h00, response);
        if (response !== 8'h56) $fatal(1, "LBA[23:16] %02h", response);
        spi_send(1'b0, 8'h00, response);
        if (response !== 8'h34) $fatal(1, "LBA[15:8] %02h", response);
        spi_send(1'b0, 8'h00, response);
        if (response !== 8'h12) $fatal(1, "LBA[7:0] %02h", response);
        spi_cs_n = 1'b1;
        @(posedge clk); #1;
        if (spi_irq_n !== 1'b1)
            $fatal(1, "SDC IRQ did not deassert after status poll");

        // Companion SDC_IMAGE(0x08), subcommand 0x02 streams 512 bytes
        // into the four synchronous BSRAM banks.
        spi_cs_n = 1'b0;
        spi_send(1'b1, 8'h08, response);
        if (response !== 8'h80) $fatal(1, "SDC_IMAGE command response %02h", response);
        spi_send(1'b0, 8'h02, response);
        spi_send(1'b0, 8'h00, response);
        for (i = 0; i < 512; i = i + 1) begin
            expected_byte = (i ^ 8'hA5) & 8'hFF;
            spi_send(1'b0, expected_byte, response);
        end
        spi_cs_n = 1'b1;
        repeat (3) @(posedge clk);
        if (spi_irq_n !== 1'b1)
            $fatal(1, "SDC IRQ unexpectedly active after sector transfer");

        bus_read(8'h00, 2'd0, value);
        if (value[0] || !value[1] || value[4])
            $fatal(1, "sector-read completion status incorrect: %08h", value);

        // The CPU sees the same 512-byte buffer through DATA FIFO reads.
        bus_write(8'h00, 2'd0, 32'h00000003); // reset pointer/status only
        for (i = 0; i < 8; i = i + 1) begin
            bus_read(8'h1C, 2'd0, value);
            expected_byte = (i ^ 8'hA5) & 8'hFF;
            if (value[7:0] !== expected_byte)
                $fatal(1, "CPU sector byte %0d expected %02h got %02h",
                       i, expected_byte, value[7:0]);
        end

        // Put a known word into the sector RAM and ask the Companion to read
        // the sector back from FPGA memory (SDC_MCU_READ command 0x03).
        bus_write(8'h00, 2'd0, 32'h00000003);
        bus_write(8'h1C, 2'd2, 32'h11223344);
        bus_write(8'h00, 2'd0, 32'h00000003);
        bus_read(8'h1C, 2'd2, value);
        if (value !== 32'h11223344)
            $fatal(1, "CPU sector word expected 11223344 got %08h", value);
        bus_write(8'h00, 2'd0, 32'h00000002);
        spi_cs_n = 1'b0;
        spi_send(1'b1, 8'h03, response);
        spi_send(1'b0, 8'h00, response);
        spi_send(1'b0, 8'h00, response);
        spi_send(1'b0, 8'h00, response);
        spi_send(1'b0, 8'h00, response);
        spi_send(1'b0, 8'h00, response);
        spi_send(1'b0, 8'h00, response); // response pipeline + 5-byte command header
        if (response !== 8'h11)
            $fatal(1, "Companion sector byte 0 expected 11 got %02h", response);
        spi_send(1'b0, 8'h00, response);
        if (response !== 8'h22)
            $fatal(1, "Companion sector byte 1 expected 22 got %02h", response);
        spi_send(1'b0, 8'h00, response);
        if (response !== 8'h33)
            $fatal(1, "Companion sector byte 2 expected 33 got %02h", response);
        spi_send(1'b0, 8'h00, response);
        if (response !== 8'h44)
            $fatal(1, "Companion sector byte 3 expected 44 got %02h", response);
        spi_cs_n = 1'b1;

        // Companion's optional SDC_IMAGE subcommand 0x00 readiness handshake,
        // matching the Next186 implementation byte-for-byte.
        spi_cs_n = 1'b0;
        spi_send(1'b1, 8'h08, response);
        spi_send(1'b0, 8'h00, response); // subcommand
        spi_send(1'b0, 8'h00, response); // image id
        spi_send(1'b0, 8'h00, response); // count 2: ready marker
        if (response !== 8'h80)
            $fatal(1, "SDC_IMAGE probe ready marker expected 80 got %02h", response);
        spi_send(1'b0, 8'h00, response); // count 3: zero
        if (response !== 8'h00)
            $fatal(1, "SDC_IMAGE probe zero marker expected 00 got %02h", response);
        spi_send(1'b0, 8'h00, response); // count 4: image present
        if (response !== 8'h01)
            $fatal(1, "SDC_IMAGE probe image-present expected 01 got %02h", response);
        spi_cs_n = 1'b1;

        // Exercise the opposite direction: MCU -> FPGA using SDC_MCU_WRITE
        // (command 0x05, four dummy/header bytes, then 512 data bytes).
        bus_write(8'h00, 2'd0, 32'h00000003);
        bus_write(8'h00, 2'd0, 32'h00000002);
        spi_cs_n = 1'b0;
        spi_send(1'b1, 8'h05, response);
        repeat (4) spi_send(1'b0, 8'h00, response);
        for (i = 0; i < 512; i = i + 1) begin
            expected_byte = (i ^ 8'h5A) & 8'hFF;
            spi_send(1'b0, expected_byte, response);
        end
        spi_cs_n = 1'b1;
        repeat (3) @(posedge clk);
        bus_read(8'h00, 2'd0, value);
        if (value[0] || !value[1] || value[4])
            $fatal(1, "MCU_WRITE completion status incorrect: %08h", value);
        bus_write(8'h00, 2'd0, 32'h00000003);
        for (i = 0; i < 8; i = i + 1) begin
            bus_read(8'h1C, 2'd0, value);
            expected_byte = (i ^ 8'h5A) & 8'hFF;
            if (value[7:0] !== expected_byte)
                $fatal(1, "MCU_WRITE CPU readback byte %0d expected %02h got %02h",
                       i, expected_byte, value[7:0]);
        end

        $display("PASS: SH7709 Companion SDC register, handshake, IRQ, LBA, sector and bidirectional BSRAM tests");
        $finish;
    end
endmodule
