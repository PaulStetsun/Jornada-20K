`default_nettype wire

// MicroSD SPI Master + SoC Control Registers (Area 5: 0x14000000 / P2 0xB4000000).
// Uses the exact same Tang Nano 20K MicroSD pins as Next186-Tang-Nano-20K:
//   spi_clk=83, spi_mosi=82, spi_miso=84, mmc_ncs=81, spi_pup[1:0]=85,80.
//
// Register map:
//   0x00 SD_DATA  (R/W): Write byte -> starts 8-bit SPI transfer; Read -> RX byte
//   0x04 SD_CTRL  (R/W): [0]=CS_N (1=idle), [1]=FAST_CLK (0=~200kHz, 1=~10.8MHz), [7]=BUSY (RO)
//   0x08 SOC_CTRL (R/W): [0]=BOOT_OVERLAY_OFF (1=Area 0 -> SDRAM), [1]=SCALE_2X, [7:2]=LED_SW
//   0x0C SOC_STAT (RO) : [9:0]=pen_x, [17:10]=pen_y_half, [18]=pen_down, [19]=sdram_ok, [27:20]=last_hid
//   0x10 MOUSE_ABS(RO) : [9:0]=pen_x (0..639), [24:16]=pen_y (0..359), [27:25]=buttons (L/R/M)
//   0x14 KBD_FIFO (RO) : [7:0]=USB HID event ([7]=break, [6:0]=usage), [8]=valid (pop-on-read)
module jornada_sd_spi (
    input  wire        clk,
    input  wire        reset,

    input  wire        reg_req,
    input  wire        reg_wr,
    input  wire [4:0]  reg_addr,
    input  wire [31:0] reg_wdata,
    output reg         reg_ack,
    output reg  [31:0] reg_rdata,

    // Status inputs
    input  wire [9:0]  pen_x,
    input  wire [8:0]  pen_y,
    input  wire        pen_down,
    input  wire [2:0]  mouse_buttons,
    input  wire        sdram_init_done,
    input  wire        kbd_strobe,
    input  wire [7:0]  last_hid_event,

    // SoC control outputs
    output reg         boot_overlay_off,
    output reg         scale_2x_reg,
    output reg  [5:0]  led_sw,

    // Physical MicroSD SPI pins
    output reg         mmc_ncs,
    output reg         spi_clk,
    output wire        spi_mosi,
    input  wire        spi_miso,
    output wire [1:0]  spi_pup
);

    assign spi_pup = 2'b11;

    reg        fast_clk;
    reg        busy;
    reg [7:0]  shift_tx;
    reg [7:0]  shift_rx;
    reg [3:0]  bit_cnt;
    reg [5:0]  clk_div;
    reg        spi_phase;

    assign spi_mosi = busy ? shift_tx[7] : 1'b1;

    wire [5:0] div_limit = fast_clk ? 6'd3 : 6'd61; // 24.75MHz/(2*(61+1)) = 200kHz; fast = 3.09MHz (clean, zero retries!)

    // 16-entry circular FIFO for RP2040 USB HID keyboard events (pop-on-read at 0x14)
    reg [7:0] kbd_fifo [0:15];
    reg [3:0] kbd_wr_ptr;
    reg [3:0] kbd_rd_ptr;
    wire      kbd_empty = (kbd_wr_ptr == kbd_rd_ptr);
    wire      kbd_full  = ((kbd_wr_ptr + 4'd1) == kbd_rd_ptr);

    always @(posedge clk) begin
        if (reset) begin
            reg_ack          <= 1'b0;
            reg_rdata        <= 32'd0;
            boot_overlay_off <= 1'b0;
            scale_2x_reg     <= 1'b0;
            led_sw           <= 6'd0;
            mmc_ncs          <= 1'b1;
            fast_clk         <= 1'b0;
            busy             <= 1'b0;
            spi_clk          <= 1'b0;
            shift_tx         <= 8'hFF;
            shift_rx         <= 8'hFF;
            bit_cnt          <= 4'd0;
            clk_div          <= 6'd0;
            spi_phase        <= 1'b0;
            kbd_wr_ptr       <= 4'd0;
            kbd_rd_ptr       <= 4'd0;
        end else begin
            reg_ack <= 1'b0;

            // Push RP2040 USB keyboard event into FIFO
            if (kbd_strobe && !kbd_full) begin
                kbd_fifo[kbd_wr_ptr] <= last_hid_event;
                kbd_wr_ptr           <= kbd_wr_ptr + 4'd1;
            end

            // SPI shift engine (Mode 0: CPOL=0, CPHA=0)
            if (busy) begin
                if (clk_div == div_limit) begin
                    clk_div <= 6'd0;
                    if (!spi_phase) begin
                        // Rising edge of SCLK: sample MISO
                        spi_clk   <= 1'b1;
                        spi_phase <= 1'b1;
                        shift_rx  <= {shift_rx[6:0], spi_miso};
                    end else begin
                        // Falling edge of SCLK: shift MOSI
                        spi_clk   <= 1'b0;
                        spi_phase <= 1'b0;
                        if (bit_cnt == 4'd7) begin
                            busy <= 1'b0;
                        end else begin
                            bit_cnt  <= bit_cnt + 4'd1;
                            shift_tx <= {shift_tx[6:0], 1'b1};
                        end
                    end
                end else begin
                    clk_div <= clk_div + 6'd1;
                end
            end else begin
                spi_clk <= 1'b0;
            end

            // CPU register interface
            if (reg_req && !reg_ack) begin
                reg_ack <= 1'b1;
                if (reg_wr) begin
                    case (reg_addr[4:2])
                        3'd0: begin
                            // Start 8-bit SPI transfer
                            shift_tx  <= reg_wdata[7:0];
                            busy      <= 1'b1;
                            bit_cnt   <= 4'd0;
                            clk_div   <= 6'd0;
                            spi_phase <= 1'b0;
                            spi_clk   <= 1'b0;
                        end
                        3'd1: begin
                            mmc_ncs  <= reg_wdata[0];
                            fast_clk <= reg_wdata[1];
                        end
                        3'd2: begin
                            boot_overlay_off <= reg_wdata[0];
                            scale_2x_reg     <= reg_wdata[1];
                            led_sw           <= reg_wdata[7:2];
                        end
                        default: ;
                    endcase
                end else begin
                    case (reg_addr[4:2])
                        3'd0: reg_rdata <= {24'd0, shift_rx};
                        3'd1: reg_rdata <= {24'd0, busy, 5'd0, fast_clk, mmc_ncs};
                        3'd2: reg_rdata <= {24'd0, led_sw, scale_2x_reg, boot_overlay_off};
                        3'd3: reg_rdata <= {4'd0, last_hid_event, sdram_init_done, pen_down, pen_y[8:1], pen_x};
                        3'd4: reg_rdata <= {4'd0, mouse_buttons, pen_y, 6'd0, pen_x};
                        3'd5: begin
                            if (!kbd_empty) begin
                                reg_rdata  <= {23'd0, 1'b1, kbd_fifo[kbd_rd_ptr]};
                                kbd_rd_ptr <= kbd_rd_ptr + 4'd1;
                            end else begin
                                reg_rdata  <= 32'd0;
                            end
                        end
                        default: reg_rdata <= 32'd0;
                    endcase
                end
            end
        end
    end

endmodule

`default_nettype wire
