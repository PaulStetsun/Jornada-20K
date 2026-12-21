`default_nettype wire

// SH7709 On-Chip 10-bit ADC (0xA4000180..0xA400019F) for Jornada 620LX Touch Panel.
// Converts logical RP2040 mouse/pen coordinates (pen_x: 0..639, pen_y: 0..239)
// into 10-bit SH7709 ADC channel values:
//   Channel 0 (ADDRA, 0x00/0x02): Touch Y (scaled 0..1023)
//   Channel 1 (ADDRB, 0x04/0x06): Touch X (scaled 0..1023)
//   Channel 2 (ADDRC, 0x08/0x0A): Main battery level (0x3FF = full)
//   Channel 3 (ADDRD, 0x0C/0x0E): Backup battery level (0x3FF = full)
//   ADCSR (0x10): [7]=ADF, [6]=ADIE, [5]=ADST, [4]=MULTI, [3]=CKS, [2:0]=CH
//   ADCR  (0x12): trigger/control
module jornada_sh7709_adc (
    input  wire       clk,
    input  wire       reset,

    input  wire       reg_req,
    input  wire       reg_wr,
    input  wire [4:0] reg_addr,
    input  wire [7:0] reg_wdata,
    output reg        reg_ack,
    output reg [31:0] reg_rdata,

    input  wire [9:0] pen_x,
    input  wire [7:0] pen_y,
    input  wire       pen_down,

    output wire       adc_irq
);

    reg [7:0] adcsr;
    reg [7:0] adcr;
    reg [9:0] addr_a, addr_b, addr_c, addr_d;

    // Linear scale: pen_x (0..639) -> ~64..960, pen_y (0..239) -> ~64..960
    wire [9:0] scaled_x = 10'd64 + pen_x + (pen_x >> 2) + (pen_x >> 3);
    wire [9:0] scaled_y = 10'd64 + {pen_y, 1'b0} + {1'b0, pen_y} + {2'b0, pen_y[7:1]};

    assign adc_irq = adcsr[7] && adcsr[6];

    reg [7:0] rbyte;
    always @(posedge clk) begin
        if (reset) begin
            reg_ack   <= 1'b0;
            reg_rdata <= 32'd0;
            adcsr     <= 8'h00;
            adcr      <= 8'h3F;
            addr_a    <= 10'd512;
            addr_b    <= 10'd512;
            addr_c    <= 10'h3FF;
            addr_d    <= 10'h3FF;
        end else begin
            reg_ack <= 1'b0;

            // Instant conversion completion when software sets ADST (bit 5)
            if (adcsr[5]) begin
                addr_a   <= scaled_y;
                addr_b   <= scaled_x;
                addr_c   <= 10'h3FF;
                addr_d   <= 10'h3FF;
                adcsr[5] <= 1'b0;
                adcsr[7] <= 1'b1; // ADF = 1
            end

            if (reg_req && !reg_ack) begin
                reg_ack <= 1'b1;
                if (reg_wr) begin
                    case (reg_addr)
                        5'h10: begin
                            // Writing 0 to ADF clears it; writing 1 keeps it
                            adcsr[7]   <= adcsr[7] & reg_wdata[7];
                            adcsr[6:0] <= reg_wdata[6:0];
                        end
                        5'h12: adcr <= reg_wdata;
                        default: ;
                    endcase
                end else begin
                    case (reg_addr)
                        5'h00: rbyte = addr_a[9:2];
                        5'h02: rbyte = {addr_a[1:0], 6'd0};
                        5'h04: rbyte = addr_b[9:2];
                        5'h06: rbyte = {addr_b[1:0], 6'd0};
                        5'h08: rbyte = addr_c[9:2];
                        5'h0A: rbyte = {addr_c[1:0], 6'd0};
                        5'h0C: rbyte = addr_d[9:2];
                        5'h0E: rbyte = {addr_d[1:0], 6'd0};
                        5'h10: rbyte = adcsr;
                        5'h12: rbyte = adcr;
                        default: rbyte = 8'h00;
                    endcase
                    reg_rdata <= {4{rbyte}};
                end
            end
        end
    end

endmodule

`default_nettype wire
