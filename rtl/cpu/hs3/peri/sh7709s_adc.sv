// SH7709 on-chip 10-bit ADC register model for the Jornada 620LX touch panel.
//
// Register addresses are the Area-1 P-bus offsets:
//   ADDRAH/L 0x80/0x82, ADDRBH/L 0x84/0x86,
//   ADDRCH/L 0x88/0x8A, ADDRDH/L 0x8C/0x8E,
//   ADCSR 0x90, ADCR 0x92.
//
// This model implements single-channel conversions used by the Jornada touch
// driver. Channel 1 is Y and channel 2 is X. Other channels return zero.
// ADCSR.ADF is cleared by writing zero; ADST starts a bounded conversion.
module sh7709s_adc (
    input  wire        i_CLK,
    input  wire        i_POR_n,
    input  wire        i_CEN,

    input  wire        i_REG_STB,
    input  wire        i_REG_WE,
    input  wire [1:0]  i_REG_SIZE,
    input  wire [7:0]  i_REG_ADDR,
    input  wire [31:0] i_REG_WDATA,
    output reg  [31:0] o_REG_RDATA,

    input  wire [9:0]  i_ADC_CHANNEL1,
    input  wire [9:0]  i_ADC_CHANNEL2,
    input  wire [7:0]  i_SCPT_O,
    input  wire [7:0]  i_SCPT_OE,
    output wire        o_ADC_REQ
);
    reg [7:0] adcsr;
    reg [7:0] adcr;
    reg [9:0] addra;
    reg [9:0] addrb;
    reg [9:0] addrc;
    reg [9:0] addrd;
    reg [2:0] conversion_channel;
    reg [5:0] conversion_count;
    reg       adf_read;

    assign o_ADC_REQ = adcsr[7] & adcsr[6];

    always @* begin
        o_REG_RDATA = 32'h0000_0000;
        case (i_REG_ADDR)
            8'h80: o_REG_RDATA = {24'd0, addra[9:2]};
            8'h82: o_REG_RDATA = {24'd0, addra[1:0], 6'd0};
            8'h84: o_REG_RDATA = {24'd0, addrb[9:2]};
            8'h86: o_REG_RDATA = {24'd0, addrb[1:0], 6'd0};
            8'h88: o_REG_RDATA = {24'd0, addrc[9:2]};
            8'h8A: o_REG_RDATA = {24'd0, addrc[1:0], 6'd0};
            8'h8C: o_REG_RDATA = {24'd0, addrd[9:2]};
            8'h8E: o_REG_RDATA = {24'd0, addrd[1:0], 6'd0};
            8'h90: o_REG_RDATA = {24'd0, adcsr};
            // SH7709 ADCR stores TRGE[7:6]; bits [5:0] read as ones.
            8'h92: o_REG_RDATA = {24'd0, (adcr | 8'h3F)};
            default: o_REG_RDATA = 32'h0000_0000;
        endcase
    end

    always @(posedge i_CLK or negedge i_POR_n) begin
        if (!i_POR_n) begin
            adcsr <= 8'h00;
            adcr <= 8'h00;
            addra <= 10'd0;
            addrb <= 10'd0;
            addrc <= 10'd0;
            addrd <= 10'd0;
            conversion_channel <= 3'd0;
            conversion_count <= 6'd0;
            adf_read <= 1'b0;
        end else if (i_CEN) begin
            if (i_REG_STB && !i_REG_WE && i_REG_ADDR == 8'h90 && adcsr[7])
                adf_read <= 1'b1;
            if (i_REG_STB && i_REG_WE) begin
                case (i_REG_ADDR)
                    8'h90: begin
                        // ADF is a write-zero-to-clear status bit.
                        // ADF is read-before-clear in the SH7709 model.
                        if (!i_REG_WDATA[7] && adf_read) begin
                            adcsr[7] <= 1'b0;
                            adf_read <= 1'b0;
                        end
                        adcsr[6] <= i_REG_WDATA[6];
                        adcsr[4:0] <= i_REG_WDATA[4:0];
                        if (i_REG_WDATA[5]) begin
                            conversion_channel <= i_REG_WDATA[2:0];
                            conversion_count <= 6'd27;
                            adcsr[5] <= 1'b1;
                            adcsr[7] <= 1'b0;
                        end else begin
                            adcsr[5] <= 1'b0;
                            conversion_count <= 6'd0;
                        end
                    end
                    // SH7709 only stores ADCR[7:6]; readback forces [5:0] high.
                    8'h92: adcr <= i_REG_WDATA[7:0] & 8'hC0;
                    default: ;
                endcase
            end

            if (conversion_count != 0) begin
                if (conversion_count == 6'd1) begin
                    case (conversion_channel)
                        3'd0: addra <= 10'd0;
                        // The 620LX driver enables SCPT scan and selects
                        // each axis before triggering its ADC conversion.
                        3'd1: addrb <= (i_SCPT_OE[5] && i_SCPT_OE[1] && i_SCPT_O[5] &&
                                       !i_SCPT_O[1]) ? i_ADC_CHANNEL1 : 10'd0;
                        3'd2: addrc <= (i_SCPT_OE[5] && i_SCPT_O[5] &&
                                       i_SCPT_O[1] && i_SCPT_OE[0] &&
                                       !i_SCPT_O[0]) ? i_ADC_CHANNEL2 : 10'd0;
                        3'd3: addrd <= 10'd0;
                        default: ;
                    endcase
                    conversion_count <= 6'd0;
                    adcsr[5] <= 1'b0;
                    adcsr[7] <= 1'b1;
                end else begin
                    conversion_count <= conversion_count - 6'd1;
                end
            end
        end
    end
endmodule
