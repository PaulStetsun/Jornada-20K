`timescale 1ns/1ps
module tb_sh7709s_spi_sd;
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

    wire sd_cs_n;
    wire sd_sck;
    wire sd_mosi;
    reg sd_miso = 1'b1;

    sh7709s_spi_sd dut (
        .i_CLK(clk), .i_RESET(reset), .i_CEN(cen),
        .i_REG_STB(reg_stb), .i_REG_WE(reg_we),
        .i_REG_SIZE(reg_size), .i_REG_ADDR(reg_addr),
        .i_REG_WDATA(reg_wdata), .o_REG_RDATA(reg_rdata),
        .o_SD_CS_N(sd_cs_n), .o_SD_SCK(sd_sck),
        .o_SD_MOSI(sd_mosi), .i_SD_MISO(sd_miso)
    );

    reg [7:0] reply_byte = 8'h3C;
    reg [7:0] mosi_capture = 8'h00;
    integer miso_bit = 0;
    integer sampled_bits = 0;
    integer timeout_count = 0;

    always @(posedge sd_sck) begin
        if (!sd_cs_n) begin
            mosi_capture <= {mosi_capture[6:0], sd_mosi};
            sampled_bits <= sampled_bits + 1;
        end
    end

    always @(negedge sd_sck) begin
        if (!sd_cs_n && miso_bit < 7) begin
            miso_bit = miso_bit + 1;
            sd_miso = reply_byte[7-miso_bit];
        end
    end

    task bus_write;
        input [7:0] address;
        input [31:0] value;
        begin
            @(negedge clk);
            reg_addr = address;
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
        output [31:0] value;
        begin
            @(negedge clk);
            reg_addr = address;
            reg_we = 1'b0;
            reg_stb = 1'b1;
            @(posedge clk); #1;
            value = reg_rdata;
            @(negedge clk);
            reg_stb = 1'b0;
        end
    endtask

    task wait_spi_done;
        reg [31:0] status;
        begin
            timeout_count = 0;
            status = 32'd1;
            while (status[0] && timeout_count < 10000) begin
                bus_read(8'h08, status);
                timeout_count = timeout_count + 1;
            end
            if (status[0])
                $fatal(1, "SPI transfer timed out");
        end
    endtask

    reg [31:0] value;
    integer i;

    initial begin
        repeat (4) @(posedge clk);
        @(negedge clk); reset = 1'b0;

        bus_read(8'h08, value);
        if (value[1:0] !== 2'b00)
            $fatal(1, "reset status should be idle: %08h", value);
        if (sd_cs_n !== 1'b1 || sd_sck !== 1'b0 || sd_mosi !== 1'b1)
            $fatal(1, "SD pins must reset to safe SPI idle levels");

        // Select the card and transfer 0xA5 while the card returns 0x3C.
        bus_write(8'h04, 32'h00000000);
        if (sd_cs_n !== 1'b0)
            $fatal(1, "CS should be active low");
        sd_miso = reply_byte[7];
        miso_bit = 0;
        sampled_bits = 0;
        mosi_capture = 8'h00;
        bus_write(8'h0C, 32'h00000000); // fastest divider for simulation
        bus_write(8'h00, 32'h000000A5);
        wait_spi_done();
        bus_read(8'h00, value);
        if (value[7:0] !== reply_byte)
            $fatal(1, "SPI receive expected %02h got %02h", reply_byte, value[7:0]);
        if (mosi_capture !== 8'hA5 || sampled_bits != 8)
            $fatal(1, "SPI transmit expected A5, captured %02h (%0d bits)",
                   mosi_capture, sampled_bits);
        if (sd_sck !== 1'b0)
            $fatal(1, "SCK must return to idle-low after a byte");

        // A second write while shifting must set overrun rather than
        // corrupting the in-flight byte.
        bus_write(8'h0C, 32'h000000FF); // deliberately slow divider
        bus_write(8'h00, 32'h00000096);
        bus_write(8'h00, 32'h00000069);
        bus_read(8'h08, value);
        if (value[1] !== 1'b1)
            $fatal(1, "second DATA write during BUSY must set overrun");
        bus_write(8'h08, 32'h00000002);
        bus_read(8'h08, value);
        if (value[1] !== 1'b0)
            $fatal(1, "overrun W1C clear failed");
        wait_spi_done();

        bus_write(8'h04, 32'h00000001);
        if (sd_cs_n !== 1'b1 || sd_mosi !== 1'b1)
            $fatal(1, "card deselect / MOSI idle level failed");

        $display("PASS: SH7709 native SD SPI host byte framing, mode-0 timing, register map and overrun handling");
        $finish;
    end
endmodule
