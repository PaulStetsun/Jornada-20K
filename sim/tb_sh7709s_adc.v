`timescale 1ns/1ps
module tb_sh7709s_adc;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg por_n = 1'b0;
    reg cen = 1'b1;
    reg reg_stb = 1'b0;
    reg reg_we = 1'b0;
    reg [1:0] reg_size = 2'd0;
    reg [7:0] reg_addr = 8'd0;
    reg [31:0] reg_wdata = 32'd0;
    wire [31:0] reg_rdata;

    reg [9:0] channel1 = 10'h2AA;
    reg [9:0] channel2 = 10'h155;
    reg [7:0] scpt_o = 8'h20;  // scan enabled, Y select low
    reg [7:0] scpt_oe = 8'hFF;
    wire adc_req;

    sh7709s_adc dut (
        .i_CLK(clk),
        .i_POR_n(por_n),
        .i_CEN(cen),
        .i_REG_STB(reg_stb),
        .i_REG_WE(reg_we),
        .i_REG_SIZE(reg_size),
        .i_REG_ADDR(reg_addr),
        .i_REG_WDATA(reg_wdata),
        .o_REG_RDATA(reg_rdata),
        .i_ADC_CHANNEL1(channel1),
        .i_ADC_CHANNEL2(channel2),
        .i_SCPT_O(scpt_o),
        .i_SCPT_OE(scpt_oe),
        .o_ADC_REQ(adc_req)
    );

    task write_reg;
        input [7:0] address;
        input [7:0] value;
        begin
            @(negedge clk);
            reg_stb = 1'b1;
            reg_we = 1'b1;
            reg_addr = address;
            reg_wdata = {24'd0, value};
            @(posedge clk);
            #1;
            @(negedge clk);
            reg_stb = 1'b0;
            reg_we = 1'b0;
            reg_wdata = 32'd0;
        end
    endtask

    task read_reg;
        input [7:0] address;
        output [7:0] value;
        begin
            @(negedge clk);
            reg_stb = 1'b1;
            reg_we = 1'b0;
            reg_addr = address;
            #1;
            value = reg_rdata[7:0];
            @(negedge clk);
            reg_stb = 1'b0;
        end
    endtask

    reg [7:0] value;
    integer timeout;

    initial begin
        repeat (4) @(posedge clk);
        @(negedge clk);
        por_n = 1'b1;
        repeat (2) @(posedge clk);

        // ADCR exposes only TRGE[7:6]; reserved low bits read as ones.
        read_reg(8'h92, value);
        if (value !== 8'h3F)
            $fatal(1, "ADCR reserved-bit readback expected 3F, got %h", value);
        write_reg(8'h92, 8'hC0);
        read_reg(8'h92, value);
        if (value !== 8'hFF)
            $fatal(1, "ADCR trigger bits/reserved readback expected FF, got %h", value);

        // Channel 1 is the Jornada Y coordinate (ADDRB).
        // ADIE=1, ADST=1, CKS=1, channel=1.
        write_reg(8'h90, 8'h69);
        read_reg(8'h90, value);
        if (!value[5] || value[7])
            $fatal(1, "ADC did not enter BUSY state: ADCSR=%h", value);
        if (adc_req)
            $fatal(1, "ADC IRQ asserted before conversion completed");

        timeout = 0;
        while (!adc_req && timeout < 100) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (!adc_req)
            $fatal(1, "ADC channel 1 conversion timed out");

        read_reg(8'h90, value);
        if (value[5] || !value[7] || !value[6])
            $fatal(1, "ADC channel 1 completion flags wrong: ADCSR=%h", value);
        read_reg(8'h84, value);
        if (value !== 8'hAA)
            $fatal(1, "ADDRBH expected AA, got %h", value);
        read_reg(8'h86, value);
        if (value !== 8'h80)
            $fatal(1, "ADDRBL expected 80, got %h", value);

        // ADF must first be observed by software, then cleared by writing zero.
        write_reg(8'h90, 8'h00);
        if (adc_req)
            $fatal(1, "ADC IRQ did not clear after ADF write-zero");

        // Channel 2 is the Jornada X coordinate (ADDRC); select X on SCPT.
        scpt_o = 8'h22; // SCAN enabled, SCAN_Y high, SCAN_X low
        write_reg(8'h90, 8'h6A);
        timeout = 0;
        while (!adc_req && timeout < 100) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (!adc_req)
            $fatal(1, "ADC channel 2 conversion timed out");
        read_reg(8'h88, value);
        if (value !== 8'h55)
            $fatal(1, "ADDRCH expected 55, got %h", value);
        read_reg(8'h8A, value);
        if (value !== 8'h40)
            $fatal(1, "ADDRCL expected 40, got %h", value);

        $display("PASS: SH7709 ADC control, conversion, data format and interrupt request");
        $finish;
    end

    initial begin
        #100_000;
        $fatal(1, "timeout waiting for SH7709 ADC test");
    end
endmodule
