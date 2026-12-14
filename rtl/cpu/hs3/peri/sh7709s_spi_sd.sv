// SH7709S BSC peripheral: byte-wide SPI host for the Tang Nano 20K microSD slot.
//
// Register window (P2 alias 0xA4000200..0xA400020F):
//   +0x00 DATA     write starts one 8-bit transfer; read returns received byte
//   +0x04 CONTROL  bit 0 = SD_CS_N (1 deselected, 0 selected)
//   +0x08 STATUS   bit 0 = transfer busy, bit 1 = overrun (write 2 to clear)
//   +0x0C DIVIDER  half-period divider; SCK = i_CLK / (2*(DIVIDER+1))
//
// SPI mode 0: MOSI changes while SCK is low; MISO is sampled on rising edges.
// SD protocol sequencing (CMD0/CMD8/ACMD41/CMD17/CMD24, response tokens,
// sector CRC handling) is performed by the freestanding SH-3 driver.
module sh7709s_spi_sd (
    input  wire        i_CLK,
    input  wire        i_RESET,
    input  wire        i_CEN,

    input  wire        i_REG_STB,
    input  wire        i_REG_WE,
    input  wire [1:0]  i_REG_SIZE,
    input  wire [7:0]  i_REG_ADDR,
    input  wire [31:0] i_REG_WDATA,
    output reg  [31:0] o_REG_RDATA,

    output reg         o_SD_CS_N,
    output reg         o_SD_SCK,
    output reg         o_SD_MOSI,
    input  wire        i_SD_MISO
);
    reg [7:0] rx_data;
    reg [7:0] tx_shift;
    reg [7:0] rx_shift;
    reg [7:0] divider;
    reg [7:0] divider_count;
    reg [2:0] bit_count;
    reg       phase_high;
    reg       busy;
    reg       overrun;

    always @* begin
        o_REG_RDATA = 32'h0000_0000;
        case (i_REG_ADDR)
            8'h00: o_REG_RDATA = {24'h000000, rx_data};
            8'h04: o_REG_RDATA = {31'd0, o_SD_CS_N};
            8'h08: o_REG_RDATA = {30'd0, overrun, busy};
            8'h0C: o_REG_RDATA = {24'd0, divider};
            default: o_REG_RDATA = 32'h0000_0000;
        endcase
    end

    always @(posedge i_CLK) begin
        if (i_RESET) begin
            rx_data        <= 8'hFF;
            tx_shift       <= 8'hFF;
            rx_shift       <= 8'h00;
            divider        <= 8'd95; // 337.5 kHz at 64.8 MHz: below the 400 kHz init limit
            divider_count  <= 8'd0;
            bit_count      <= 3'd0;
            phase_high     <= 1'b0;
            busy           <= 1'b0;
            overrun        <= 1'b0;
            o_SD_CS_N      <= 1'b1;
            o_SD_SCK       <= 1'b0;
            o_SD_MOSI      <= 1'b1;
        end else if (i_CEN) begin
            if (i_REG_STB && i_REG_WE) begin
                case (i_REG_ADDR)
                    8'h00: begin
                        if (!busy) begin
                            tx_shift      <= i_REG_WDATA[7:0];
                            rx_shift      <= 8'h00;
                            bit_count     <= 3'd7;
                            divider_count <= 8'd0;
                            phase_high    <= 1'b0;
                            busy          <= 1'b1;
                            o_SD_SCK      <= 1'b0;
                            o_SD_MOSI     <= i_REG_WDATA[7];
                        end else begin
                            overrun <= 1'b1;
                        end
                    end
                    8'h04: begin
                        o_SD_CS_N <= i_REG_WDATA[0];
                        // Keep the SPI clock in its idle-low state when the
                        // card is deselected.
                        if (i_REG_WDATA[0] && !busy)
                            o_SD_SCK <= 1'b0;
                    end
                    8'h08: begin
                        if (i_REG_WDATA[1])
                            overrun <= 1'b0;
                    end
                    8'h0C: divider <= i_REG_WDATA[7:0];
                    default: ;
                endcase
            end

            if (busy) begin
                if (divider_count >= divider) begin
                    divider_count <= 8'd0;
                    if (!phase_high) begin
                        // Leading edge: sample the card's MISO bit.
                        o_SD_SCK   <= 1'b1;
                        rx_shift   <= {rx_shift[6:0], i_SD_MISO};
                        phase_high <= 1'b1;
                    end else begin
                        // Trailing edge: prepare the next MOSI bit.
                        o_SD_SCK   <= 1'b0;
                        phase_high <= 1'b0;
                        if (bit_count == 3'd0) begin
                            rx_data   <= rx_shift;
                            busy      <= 1'b0;
                            o_SD_MOSI <= 1'b1;
                        end else begin
                            bit_count <= bit_count - 3'd1;
                            tx_shift  <= {tx_shift[6:0], 1'b1};
                            o_SD_MOSI <= tx_shift[6];
                        end
                    end
                end else begin
                    divider_count <= divider_count + 8'd1;
                end
            end
        end
    end
endmodule
