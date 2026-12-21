`default_nettype wire

// Hitachi HD64461 Companion Controller + Real 640x240 Framebuffer Scanout
// for Jornada-20K (Tang Nano 20K).
//
// Register map (SH-3 P2 base 0xB0000000, physical Area 4 0x10000000):
//   0x0000..0x00FF : System (SYSCR, SCPUCR, STBCR)
//   0x1000..0x10FF : LCDC (LCDCBAR, LCDCLOR, LCDCCR, LDR1-3, CLUT CPTWAR/CPTWDR, GRDOR)
//   0x2000..0x20FF : PCMCIA / CF status stub
//   0x4000..0x40FF : GPIO (GPA..GPD control/data)
//   0x5000..0x50FF : INTC (NIRR, NIMR -> active-low irq_n to SH7709)
//   0x6000..0x60FF : Timers (TCOR0, TCNT0, TCR0)
//   0x8000..0x80FF : 16550-compatible UART (115200 8N1 on Tang Nano TX/RX)
//
// Framebuffer (512 KiB in top of SDRAM: word addr 0x1E0000..0x1FFFFF,
// SH-3 P2 base 0xB2000000, physical 0x12000000):
//   - Ping-pong dual-line BSRAM buffer (2 x 320 x 32-bit words).
//   - Prefetches next scanline from SDRAM during active/blanking in clk_sdram.
//   - Supports 8bpp CLUT (640 px = 160 words/line) and 16bpp RGB565 (320 words/line).
module jornada_hd64461 #(
    parameter integer CPU_CLK_HZ = 21_600_000
) (
    input  wire        clk_cpu,
    input  wire        reset,

    // CPU register bus (Area 4, 0x10000000..0x1000FFFF)
    input  wire        reg_req,
    input  wire        reg_wr,
    input  wire [15:0] reg_addr,
    input  wire [31:0] reg_wdata,
    input  wire [3:0]  reg_wstrb,
    output reg         reg_ack,
    output reg  [31:0] reg_rdata,

    // Interrupt to SH7709 (active-low -> PTH[4] / IRQ4)
    output wire        hd64461_irq_n,

    // UART physical pins (115200 8N1)
    output reg         uart_tx,
    input  wire        uart_rx,

    // SDRAM video prefetcher port (clk_sdram = 64.8 MHz)
    input  wire        clk_sdram,
    output reg         vid_req,
    output reg  [20:0] vid_waddr,
    input  wire        vid_valid,
    input  wire [31:0] vid_rdata,

    // HDMI pixel clock domain (74.25 MHz, 1280x720@60 16:9)
    input  wire        clk_pixel,
    input  wire [10:0] pix_x,
    input  wire [9:0]  pix_y,
    input  wire        pix_active,
    input  wire        pix_panel_active,
    input  wire [9:0]  pix_panel_x,
    input  wire [8:0]  pix_panel_y,
    input  wire        scale_2x,       // 0 = native 16:9 640x360 (2x2), 1 = classic 640x240 centred (2x2)

    // Optional hardware cursor overlay (from RP2040 mouse)
    input  wire [9:0]  pen_x,
    input  wire [8:0]  pen_y,
    input  wire        pen_down,

    // Non-intrusive live CPU debug probe (triggered by '?' on UART RX)
    input  wire [31:0] dbg_pc,
    input  wire [11:0] dbg_expevt,
    input  wire [31:0] dbg_tea,

    output reg  [7:0]  out_r,
    output reg  [7:0]  out_g,
    output reg  [7:0]  out_b
);

    // -------------------------------------------------------------------------
    // Register file (16-bit HD64461 registers, little-endian aligned)
    // -------------------------------------------------------------------------
    wire [15:0] wdata16 = reg_addr[1] ? reg_wdata[31:16] : reg_wdata[15:0];

    // System
    reg [15:0] reg_syscr, reg_scpucr, reg_stbcr;

    // LCDC
    reg [15:0] reg_lcdcbar;   // base offset in 2 KiB units (default 0)
    reg [15:0] reg_lcdclor;   // line stride in bytes (default 640)
    reg [15:0] reg_lcdccr;    // bit 0..3 display ctrl; bit 15 = hw cursor enable
    reg [15:0] reg_ldr1;      // bit 6 = DON
    reg [15:0] reg_ldr2;
    reg [15:0] reg_ldr3;      // [9:5] = 0x00 (8bpp) or 0x04 (16bpp RGB565)
    reg [7:0]  clut_widx;
    reg [1:0]  clut_wphase;   // 0=R, 1=G, 2=B
    reg [5:0]  clut_wr_r, clut_wr_g;
    reg        clut_we;
    reg [7:0]  clut_we_addr;
    reg [17:0] clut_we_data;

    // Dynamic 32x32 Windows XP AND/XOR Hardware Sprite Cursor (1 SDPB BSRAM)
    reg [4:0]  cur_xhot;
    reg [4:0]  cur_yhot;
    reg        cur_we;
    reg [6:0]  cur_waddr;
    reg [15:0] cur_wdata;

    // GPIO
    reg [15:0] reg_gpacr, reg_gpbcr, reg_gpccr, reg_gpdcr;
    reg [15:0] reg_gpadr, reg_gpbdr, reg_gpcdr, reg_gpddr;

    // INTC
    reg [15:0] reg_nirr;
    reg [15:0] reg_nimr;

    // Timer 0
    reg [15:0] reg_tcor0, reg_tcnt0, reg_tcr0;
    reg [9:0]  tmr_prescale;

    // UART (16550 minimal TX + RX)
    localparam integer UART_DIV = CPU_CLK_HZ / 115200;
    reg [7:0]  uart_ier, uart_lcr, uart_mcr, uart_scr, uart_dll, uart_dlm;
    reg [7:0]  uart_tx_buf;
    reg        uart_tx_busy;
    reg [3:0]  uart_tx_bit;
    reg [9:0]  uart_tx_cnt;
    reg [9:0]  uart_tx_shift;

    reg [7:0]  uart_rx_buf;
    reg        uart_rx_ready;
    reg [2:0]  uart_rx_sync;
    reg        uart_rx_busy;
    reg [3:0]  uart_rx_bit;
    reg [9:0]  uart_rx_cnt;
    reg [7:0]  uart_rx_shift;

    wire uart_irq = (uart_ier[0] && uart_rx_ready) || (uart_ier[1] && !uart_tx_busy);
    wire [15:0] active_irqs = (reg_nirr | {10'd0, uart_irq, 5'd0}) & ~reg_nimr;
    assign hd64461_irq_n = ~(|active_irqs);

    // -------------------------------------------------------------------------
    // UART TX / RX engine (115200 8N1)
    // -------------------------------------------------------------------------
    reg uart_tx_start;
    reg [7:0] uart_tx_start_data;
    reg uart_rx_read_clr;

    // Non-intrusive '?' UART debug responder: prints "@PPPPPPPP:EEE:TTTTTTTT\r\n"
    reg        dbg_dump_active;
    reg [4:0]  dbg_dump_idx;
    reg [31:0] dbg_pc_lat, dbg_tea_lat;
    reg [11:0] dbg_exp_lat;
    reg        dbg_rx_trig;
    reg [3:0]  dbg_nib;
    reg [7:0]  dbg_ch;
    always @* begin
        dbg_nib = 4'd0;
        case (dbg_dump_idx)
            5'd1:  dbg_nib = dbg_pc_lat[31:28];
            5'd2:  dbg_nib = dbg_pc_lat[27:24];
            5'd3:  dbg_nib = dbg_pc_lat[23:20];
            5'd4:  dbg_nib = dbg_pc_lat[19:16];
            5'd5:  dbg_nib = dbg_pc_lat[15:12];
            5'd6:  dbg_nib = dbg_pc_lat[11:8];
            5'd7:  dbg_nib = dbg_pc_lat[7:4];
            5'd8:  dbg_nib = dbg_pc_lat[3:0];
            5'd10: dbg_nib = dbg_exp_lat[11:8];
            5'd11: dbg_nib = dbg_exp_lat[7:4];
            5'd12: dbg_nib = dbg_exp_lat[3:0];
            5'd14: dbg_nib = dbg_tea_lat[31:28];
            5'd15: dbg_nib = dbg_tea_lat[27:24];
            5'd16: dbg_nib = dbg_tea_lat[23:20];
            5'd17: dbg_nib = dbg_tea_lat[19:16];
            5'd18: dbg_nib = dbg_tea_lat[15:12];
            5'd19: dbg_nib = dbg_tea_lat[11:8];
            5'd20: dbg_nib = dbg_tea_lat[7:4];
            5'd21: dbg_nib = dbg_tea_lat[3:0];
            default: dbg_nib = 4'd0;
        endcase
        case (dbg_dump_idx)
            5'd0:  dbg_ch = 8'h40; // '@'
            5'd9:  dbg_ch = 8'h3A; // ':'
            5'd13: dbg_ch = 8'h3A; // ':'
            5'd22: dbg_ch = 8'h0D; // '\r'
            5'd23: dbg_ch = 8'h0A; // '\n'
            default: dbg_ch = (dbg_nib < 4'd10) ? (8'h30 + {4'd0, dbg_nib}) : (8'h37 + {4'd0, dbg_nib});
        endcase
    end

    always @(posedge clk_cpu) begin
        if (reset) begin
            uart_tx         <= 1'b1;
            uart_tx_busy    <= 1'b0;
            uart_tx_bit     <= 4'd0;
            uart_tx_cnt     <= 10'd0;
            uart_tx_shift   <= 10'h3FF;
            dbg_dump_active <= 1'b0;
            dbg_dump_idx    <= 5'd0;
            dbg_pc_lat      <= 32'd0;
            dbg_exp_lat     <= 12'd0;
            dbg_tea_lat     <= 32'd0;
        end else begin
            if (dbg_rx_trig && !dbg_dump_active) begin
                dbg_dump_active <= 1'b1;
                dbg_dump_idx    <= 5'd0;
                dbg_pc_lat      <= dbg_pc;
                dbg_exp_lat     <= dbg_expevt;
                dbg_tea_lat     <= dbg_tea;
            end
            if (!uart_tx_busy) begin
                uart_tx <= 1'b1;
                if (uart_tx_start) begin
                    uart_tx_busy  <= 1'b1;
                    uart_tx_shift <= {1'b1, uart_tx_start_data, 1'b0};
                    uart_tx_bit   <= 4'd0;
                    uart_tx_cnt   <= 10'd0;
                end else if (dbg_dump_active) begin
                    uart_tx_busy  <= 1'b1;
                    uart_tx_shift <= {1'b1, dbg_ch, 1'b0};
                    uart_tx_bit   <= 4'd0;
                    uart_tx_cnt   <= 10'd0;
                    if (dbg_dump_idx == 5'd23) dbg_dump_active <= 1'b0;
                    else                       dbg_dump_idx    <= dbg_dump_idx + 5'd1;
                end
            end else begin
                uart_tx <= uart_tx_shift[0];
                if (uart_tx_cnt == UART_DIV[9:0] - 10'd1) begin
                    uart_tx_cnt   <= 10'd0;
                    uart_tx_shift <= {1'b1, uart_tx_shift[9:1]};
                    if (uart_tx_bit == 4'd9)
                        uart_tx_busy <= 1'b0;
                    else
                        uart_tx_bit <= uart_tx_bit + 4'd1;
                end else begin
                    uart_tx_cnt <= uart_tx_cnt + 10'd1;
                end
            end
        end
    end

    always @(posedge clk_cpu) begin
        if (reset) begin
            uart_rx_sync  <= 3'b111;
            uart_rx_busy  <= 1'b0;
            uart_rx_ready <= 1'b0;
            uart_rx_buf   <= 8'd0;
            uart_rx_bit   <= 4'd0;
            uart_rx_cnt   <= 10'd0;
            uart_rx_shift <= 8'd0;
            dbg_rx_trig   <= 1'b0;
        end else begin
            dbg_rx_trig   <= 1'b0;
            uart_rx_sync <= {uart_rx_sync[1:0], uart_rx};
            if (uart_rx_read_clr)
                uart_rx_ready <= 1'b0;

            if (!uart_rx_busy) begin
                if (uart_rx_sync[2] && !uart_rx_sync[1]) begin
                    uart_rx_busy <= 1'b1;
                    uart_rx_cnt  <= UART_DIV[9:0] >> 1;
                    uart_rx_bit  <= 4'd0;
                end
            end else begin
                if (uart_rx_cnt == UART_DIV[9:0] - 10'd1) begin
                    uart_rx_cnt <= 10'd0;
                    if (uart_rx_bit == 4'd0) begin
                        uart_rx_bit <= 4'd1; // skip start bit
                    end else if (uart_rx_bit <= 4'd8) begin
                        uart_rx_shift <= {uart_rx_sync[2], uart_rx_shift[7:1]};
                        uart_rx_bit   <= uart_rx_bit + 4'd1;
                    end else begin
                        uart_rx_busy  <= 1'b0;
                        if (uart_rx_shift == 8'h3F) begin
                            dbg_rx_trig <= 1'b1;
                        end else begin
                            uart_rx_buf   <= uart_rx_shift;
                            uart_rx_ready <= 1'b1;
                        end
                    end
                end else begin
                    uart_rx_cnt <= uart_rx_cnt + 10'd1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // CPU Register Read/Write
    // -------------------------------------------------------------------------
    reg [15:0] rdata16;
    always @(posedge clk_cpu) begin
        if (reset) begin
            reg_ack      <= 1'b0;
            reg_rdata    <= 32'd0;
            reg_syscr    <= 16'h0000;
            reg_scpucr   <= 16'h0000;
            reg_stbcr    <= 16'h0000;
            reg_lcdcbar  <= 16'h0000;
            reg_lcdclor  <= 16'd640;   // default 640 bytes/line (8bpp)
            reg_lcdccr   <= 16'h8001;   // bit 15 = hw cursor on, bit 0 = display on
            reg_ldr1     <= 16'h0040;   // DON = 1
            reg_ldr2     <= 16'h0000;
            reg_ldr3     <= 16'h0004;   // 8bpp COLOR8 CLUT default (HD64461_LCDLDR3_CG_COLOR8)
            clut_widx    <= 8'd0;
            clut_wphase  <= 2'd0;
            clut_wr_r    <= 6'd0;
            clut_wr_g    <= 6'd0;
            clut_we      <= 1'b0;
            clut_we_addr <= 8'd0;
            clut_we_data <= 18'd0;
            cur_xhot     <= 5'd10;
            cur_yhot     <= 5'd10;
            cur_we       <= 1'b0;
            cur_waddr    <= 7'd0;
            cur_wdata    <= 16'd0;
            reg_gpacr    <= 16'h0000; reg_gpbcr <= 16'h0000;
            reg_gpccr    <= 16'h0000; reg_gpdcr <= 16'h0000;
            reg_gpadr    <= 16'hFFFF; reg_gpbdr <= 16'hFFFF;
            reg_gpcdr    <= 16'hFFFF; reg_gpddr <= 16'hFFFF;
            reg_nirr     <= 16'h0000;
            reg_nimr     <= 16'hFFFF;
            reg_tcor0    <= 16'hFFFF;
            reg_tcnt0    <= 16'hFFFF;
            reg_tcr0     <= 16'h0000;
            tmr_prescale <= 10'd0;
            uart_ier     <= 8'd0; uart_lcr <= 8'h03; uart_mcr <= 8'd0;
            uart_scr     <= 8'd0; uart_dll <= 8'd1;  uart_dlm <= 8'd0;
            uart_tx_start      <= 1'b0;
            uart_tx_start_data <= 8'd0;
            uart_rx_read_clr   <= 1'b0;
        end else begin
            reg_ack          <= 1'b0;
            clut_we          <= 1'b0;
            cur_we           <= 1'b0;
            uart_tx_start    <= 1'b0;
            uart_rx_read_clr <= 1'b0;

            // Simple Timer 0 countdown when enabled (TCR0[0])
            if (reg_tcr0[0]) begin
                if (tmr_prescale == 10'd1023) begin
                    tmr_prescale <= 10'd0;
                    if (reg_tcnt0 == 16'd0) begin
                        reg_tcnt0   <= reg_tcor0;
                        reg_nirr[11] <= 1'b1;
                    end else begin
                        reg_tcnt0 <= reg_tcnt0 - 16'd1;
                    end
                end else begin
                    tmr_prescale <= tmr_prescale + 10'd1;
                end
            end

            if (reg_req && !reg_ack) begin
                reg_ack <= 1'b1;
                if (reg_wr) begin
                    if (reg_addr[15:8] == 8'h11) begin
                        // 0x1100..0x11FE: 128 x 16-bit cursor sprite RAM ({xor_byte[7:0], and_byte[7:0]})
                        cur_we    <= 1'b1;
                        cur_waddr <= reg_addr[7:1];
                        cur_wdata <= wdata16;
                    end
                    case ({reg_addr[15:1], 1'b0})
                        // System
                        16'h0000: reg_syscr  <= wdata16;
                        16'h0002: reg_scpucr <= wdata16;
                        16'h0004: reg_stbcr  <= wdata16;
                        // LCDC
                        16'h1000: reg_lcdcbar <= wdata16;
                        16'h1002: reg_lcdclor <= wdata16;
                        16'h1004: reg_lcdccr  <= wdata16;
                        16'h1010: reg_ldr1    <= wdata16;
                        16'h1012: reg_ldr2    <= wdata16;
                        16'h101E,
                        16'h102A: reg_ldr3    <= wdata16;
                        16'h1040: begin
                            cur_xhot <= wdata16[4:0];
                            cur_yhot <= wdata16[12:8];
                        end
                        16'h1030: begin
                            clut_widx   <= wdata16[15:8];
                            clut_wphase <= 2'd0;
                        end
                        16'h1032: begin
                            case (clut_wphase)
                                2'd0: begin clut_wr_r <= wdata16[5:0]; clut_wphase <= 2'd1; end
                                2'd1: begin clut_wr_g <= wdata16[5:0]; clut_wphase <= 2'd2; end
                                default: begin
                                    clut_we      <= 1'b1;
                                    clut_we_addr <= clut_widx;
                                    clut_we_data <= {clut_wr_r, clut_wr_g, wdata16[5:0]};
                                    clut_widx    <= clut_widx + 8'd1;
                                    clut_wphase  <= 2'd0;
                                end
                            endcase
                        end
                        // GPIO
                        16'h4000: reg_gpacr <= wdata16;
                        16'h4002: reg_gpbcr <= wdata16;
                        16'h4004: reg_gpccr <= wdata16;
                        16'h4006: reg_gpdcr <= wdata16;
                        16'h4010: reg_gpadr <= wdata16;
                        16'h4012: reg_gpbdr <= wdata16;
                        16'h4014: reg_gpcdr <= wdata16;
                        16'h4016: reg_gpddr <= wdata16;
                        // INTC
                        16'h5000: reg_nirr  <= reg_nirr & ~wdata16; // write-1-to-clear
                        16'h5002: reg_nimr  <= wdata16;
                        // Timer 0
                        16'h6000: reg_tcor0 <= wdata16;
                        16'h6002: reg_tcnt0 <= wdata16;
                        16'h6004: reg_tcr0  <= wdata16;
                        // UART (16550 at 0x8000, stride 2)
                        16'h8000: begin
                            if (uart_lcr[7]) uart_dll <= wdata16[7:0];
                            else begin
                                uart_tx_start      <= 1'b1;
                                uart_tx_start_data <= wdata16[7:0];
                            end
                        end
                        16'h8002: begin
                            if (uart_lcr[7]) uart_dlm <= wdata16[7:0];
                            else             uart_ier <= wdata16[7:0];
                        end
                        16'h8006: uart_lcr <= wdata16[7:0];
                        16'h8008: uart_mcr <= wdata16[7:0];
                        16'h800E: uart_scr <= wdata16[7:0];
                        default: ;
                    endcase
                end else begin
                    case ({reg_addr[15:1], 1'b0})
                        16'h0000: rdata16 = reg_syscr;
                        16'h0002: rdata16 = reg_scpucr;
                        16'h0004: rdata16 = reg_stbcr;
                        16'h1000: rdata16 = reg_lcdcbar;
                        16'h1002: rdata16 = reg_lcdclor;
                        16'h1004: rdata16 = reg_lcdccr;
                        16'h1010: rdata16 = reg_ldr1;
                        16'h1012: rdata16 = reg_ldr2;
                        16'h101E,
                        16'h102A: rdata16 = reg_ldr3;
                        16'h1030: rdata16 = {clut_widx, 8'd0};
                        16'h2000: rdata16 = 16'h000C; // PCC0ISR: CD1=1, CD2=1 (no card)
                        16'h2010: rdata16 = 16'h000C; // PCC1ISR: CD1=1, CD2=1 (no card)
                        16'h4000: rdata16 = reg_gpacr;
                        16'h4002: rdata16 = reg_gpbcr;
                        16'h4004: rdata16 = reg_gpccr;
                        16'h4006: rdata16 = reg_gpdcr;
                        16'h4010: rdata16 = reg_gpadr;
                        16'h4012: rdata16 = reg_gpbdr;
                        16'h4014: rdata16 = reg_gpcdr;
                        16'h4016: rdata16 = reg_gpddr;
                        16'h5000: rdata16 = reg_nirr | {10'd0, uart_irq, 5'd0};
                        16'h5002: rdata16 = reg_nimr;
                        16'h6000: rdata16 = reg_tcor0;
                        16'h6002: rdata16 = reg_tcnt0;
                        16'h6004: rdata16 = reg_tcr0;
                        16'h8000: begin
                            if (uart_lcr[7]) rdata16 = {8'd0, uart_dll};
                            else begin
                                rdata16          = {8'd0, uart_rx_buf};
                                uart_rx_read_clr <= 1'b1;
                            end
                        end
                        16'h8002: rdata16 = uart_lcr[7] ? {8'd0, uart_dlm} : {8'd0, uart_ier};
                        16'h8004: rdata16 = {8'd0, (uart_ier[0] && uart_rx_ready) ? 8'h04 :
                                                   (uart_ier[1] && !uart_tx_busy) ? 8'h02 : 8'h01};
                        16'h8006: rdata16 = {8'd0, uart_lcr};
                        16'h8008: rdata16 = {8'd0, uart_mcr};
                        16'h800A: rdata16 = {8'd0, 1'b0, !uart_tx_busy, !uart_tx_busy, 4'b0000, uart_rx_ready};
                        16'h800C: rdata16 = 16'h00B0; // DSR/CTS/DCD
                        16'h800E: rdata16 = {8'd0, uart_scr};
                        default:  rdata16 = 16'h0000;
                    endcase
                    reg_rdata <= {rdata16, rdata16};
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 256 x 18-bit CLUT RAM (written in clk_cpu, read in clk_pixel)
    // Pre-populated with standard 16-color Windows CE palette + 6x6x6 cube + gray
    // -------------------------------------------------------------------------
    (* syn_ramstyle = "block_ram" *) reg [17:0] clut_ram [0:255];
    integer ci;
    initial begin
        // Standard Windows 16-color palette (6-bit R, G, B)
        clut_ram[0]  = {6'd0,  6'd0,  6'd0 }; // 0: Black
        clut_ram[1]  = {6'd32, 6'd0,  6'd0 }; // 1: Dark Red
        clut_ram[2]  = {6'd0,  6'd32, 6'd0 }; // 2: Dark Green
        clut_ram[3]  = {6'd32, 6'd32, 6'd0 }; // 3: Olive
        clut_ram[4]  = {6'd0,  6'd0,  6'd32}; // 4: Dark Blue
        clut_ram[5]  = {6'd32, 6'd0,  6'd32}; // 5: Purple
        clut_ram[6]  = {6'd0,  6'd32, 6'd32}; // 6: Teal (WinCE desktop!)
        clut_ram[7]  = {6'd48, 6'd48, 6'd48}; // 7: Light Gray (WinCE window!)
        clut_ram[8]  = {6'd32, 6'd32, 6'd32}; // 8: Dark Gray
        clut_ram[9]  = {6'd63, 6'd0,  6'd0 }; // 9: Bright Red
        clut_ram[10] = {6'd0,  6'd63, 6'd0 }; // 10: Bright Green
        clut_ram[11] = {6'd63, 6'd63, 6'd0 }; // 11: Yellow
        clut_ram[12] = {6'd0,  6'd0,  6'd63}; // 12: Bright Blue
        clut_ram[13] = {6'd63, 6'd0,  6'd63}; // 13: Magenta
        clut_ram[14] = {6'd0,  6'd63, 6'd63}; // 14: Cyan
        clut_ram[15] = {6'd63, 6'd63, 6'd63}; // 15: White
        for (ci = 16; ci < 256; ci = ci + 1) begin
            // RGB332 fallback ramp for indices 16..255
            clut_ram[ci] = {ci[7:5], ci[7:5], ci[4:2], ci[4:2], ci[1:0], ci[1:0], ci[1:0]};
        end
    end

    always @(posedge clk_cpu) begin
        if (clut_we)
            clut_ram[clut_we_addr] <= clut_we_data;
    end

    // -------------------------------------------------------------------------
    // Ping-Pong Dual-Line Buffer (2 lines x 320 x 32-bit = 1024 x 32-bit)
    // Instantiated directly as two Gowin SDPB (1024x16) BSRAMs so Gowin never
    // falls back to distributed RAM16 (saves ~3,200 LUTs!).
    // -------------------------------------------------------------------------
    wire       line_buf_we    = pf_active && vid_valid;
    wire [9:0] line_buf_waddr = {pf_line[0], pf_word};
    wire [9:0] line_buf_raddr = {eff_py[0], rd_word_idx};
    wire [31:0] pix_word_q;
    wire [15:0] lbuf_do_hi_u0, lbuf_do_hi_u1;

    SDPB #(
        .READ_MODE   (1'b0),
        .BIT_WIDTH_0 (16),
        .BIT_WIDTH_1 (16),
        .BLK_SEL_0   (3'b000),
        .BLK_SEL_1   (3'b000),
        .RESET_MODE  ("SYNC")
    ) u_lbuf_lo (
        .DO      ({lbuf_do_hi_u0, pix_word_q[15:0]}),
        .CLKA    (clk_sdram),
        .CEA     (line_buf_we),
        .RESETA  (1'b0),
        .CLKB    (clk_pixel),
        .CEB     (1'b1),
        .RESETB  (1'b0),
        .OCE     (1'b1),
        .BLKSELA (3'b000),
        .BLKSELB (3'b000),
        .ADA     ({line_buf_waddr, 2'b00, 2'b11}),
        .DI      ({16'd0, vid_rdata[15:0]}),
        .ADB     ({line_buf_raddr, 4'b0000})
    );

    SDPB #(
        .READ_MODE   (1'b0),
        .BIT_WIDTH_0 (16),
        .BIT_WIDTH_1 (16),
        .BLK_SEL_0   (3'b000),
        .BLK_SEL_1   (3'b000),
        .RESET_MODE  ("SYNC")
    ) u_lbuf_hi (
        .DO      ({lbuf_do_hi_u1, pix_word_q[31:16]}),
        .CLKA    (clk_sdram),
        .CEA     (line_buf_we),
        .RESETA  (1'b0),
        .CLKB    (clk_pixel),
        .CEB     (1'b1),
        .RESETB  (1'b0),
        .OCE     (1'b1),
        .BLKSELA (3'b000),
        .BLKSELB (3'b000),
        .ADA     ({line_buf_waddr, 2'b00, 2'b11}),
        .DI      ({16'd0, vid_rdata[31:16]}),
        .ADB     ({line_buf_raddr, 4'b0000})
    );

    wire mode_16bpp = (reg_ldr3[3:0] == 4'h8) || (reg_ldr3[9:5] == 5'h04);
    wire [8:0] words_per_line = mode_16bpp ? 9'd320 : 9'd160;
    wire [8:0] stride_words   = (reg_lcdclor[10:2] != 9'd0) ? reg_lcdclor[10:2] : words_per_line;

    // Effective panel coordinates on 1280x720@60 (74.25 MHz):
    //   scale_2x == 0 (default): Native 16:9 640x360 (crisp 2x2 fullscreen)
    //   scale_2x == 1 (S1):      Classic Jornada 640x240 (crisp 2x2 centred y=120..599)
    wire       classic_en   = pix_active && (pix_y >= 10'd120) && (pix_y < 10'd600);
    wire [9:0] classic_y    = pix_y - 10'd120;
    wire       eff_panel_en = scale_2x ? classic_en     : pix_active;
    wire [9:0] eff_px       = pix_x[10:1];
    wire [8:0] eff_py       = scale_2x ? classic_y[9:1] : pix_y[9:1];

    // Line prefetch trigger: near start of H-blank (pix_x == 1300), prefetch NEXT
    // source line into the opposite ping-pong bank (once every 2 HDMI lines = 44.4 us).
    reg        fetch_trig_pix;
    reg [8:0]  fetch_line_pix;
    always @(posedge clk_pixel) begin
        if (reset) begin
            fetch_trig_pix <= 1'b0;
            fetch_line_pix <= 9'd0;
        end else if (pix_x == 11'd0) begin
            if (!scale_2x) begin
                // Native 16:9 640x360
                if (pix_y == 10'd749) begin
                    fetch_line_pix <= 9'd0;
                    fetch_trig_pix <= ~fetch_trig_pix;
                end else if (pix_y < 10'd719 && pix_y[0] == 1'b1) begin
                    fetch_line_pix <= pix_y[9:1] + 9'd1;
                    fetch_trig_pix <= ~fetch_trig_pix;
                end
            end else begin
                // Classic 640x240 centred (y = 120..599)
                if (pix_y == 10'd119) begin
                    fetch_line_pix <= 9'd0;
                    fetch_trig_pix <= ~fetch_trig_pix;
                end else if (pix_y >= 10'd120 && pix_y < 10'd599 && pix_y[0] == 1'b1) begin
                    fetch_line_pix <= classic_y[9:1] + 9'd1;
                    fetch_trig_pix <= ~fetch_trig_pix;
                end
            end
        end
    end

    // Prefetch FSM in clk_sdram (64.8 MHz)
    reg        trig_s1, trig_s2, trig_prev;
    reg        pf_active;
    reg [8:0]  pf_line;
    reg [8:0]  pf_word;
    reg [17:0] pf_line_offset; // line * stride_words (up to 359 * 320 = 114880 < 2^17)

    always @(posedge clk_sdram) begin
        if (reset) begin
            trig_s1        <= 1'b0;
            trig_s2        <= 1'b0;
            trig_prev      <= 1'b0;
            pf_active      <= 1'b0;
            pf_line        <= 9'd0;
            pf_word        <= 9'd0;
            pf_line_offset <= 18'd0;
            vid_req        <= 1'b0;
            vid_waddr      <= 21'h1E0000;
        end else begin
            trig_s1   <= fetch_trig_pix;
            trig_s2   <= trig_s1;
            trig_prev <= trig_s2;

            if (trig_s2 != trig_prev) begin
                pf_active      <= 1'b1;
                pf_line        <= fetch_line_pix;
                pf_word        <= 9'd0;
                pf_line_offset <= fetch_line_pix * stride_words;
                vid_req        <= 1'b1;
                vid_waddr      <= 21'h1E0000 + {4'd0, reg_lcdcbar[7:0], 9'd0} + (fetch_line_pix * stride_words);
            end else if (pf_active) begin
                if (vid_valid) begin
                    if (pf_word + 9'd1 >= words_per_line) begin
                        pf_active <= 1'b0;
                        vid_req   <= 1'b0;
                    end else begin
                        pf_word   <= pf_word + 9'd1;
                        vid_waddr <= 21'h1E0000 + {4'd0, reg_lcdcbar[7:0], 9'd0} + pf_line_offset + (pf_word + 9'd1);
                    end
                end
            end else begin
                vid_req <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Pixel Readout Pipeline (clk_pixel = 74.25 MHz, 1280x720@60)
    // Stage 1: Read 32-bit word from SDPB line_buf
    // Stage 2: Extract 8bpp index -> single-port CLUT BSRAM lookup (or 16bpp RGB565)
    // Stage 3: Output RGB + optional hardware cursor + bezel
    // -------------------------------------------------------------------------
    wire [8:0] rd_word_idx = mode_16bpp ? eff_px[9:1] : {1'b0, eff_px[9:2]};
    reg [1:0]  px_sub_q1, px_sub_q2;
    reg        en_q1, en_q2;
    reg        act_q1, act_q2;
    reg [9:0]  px_q1, px_q2;
    reg [8:0]  py_q1, py_q2;
    reg [15:0] rgb565_q2;
    reg [17:0] clut_rgb_q2;

    wire [7:0] clut_idx_s1 = (px_sub_q1 == 2'd0) ? pix_word_q[7:0]   :
                             (px_sub_q1 == 2'd1) ? pix_word_q[15:8]  :
                             (px_sub_q1 == 2'd2) ? pix_word_q[23:16] :
                                                   pix_word_q[31:24];

    reg [9:0]  pen_x_pix;
    reg [8:0]  pen_y_pix;
    reg [4:0]  cur_xhot_pix;
    reg [4:0]  cur_yhot_pix;
    reg        cur_in_q1;
    reg [2:0]  cur_bit_q1;
    reg        cur_and_q2;
    reg        cur_xor_q2;

    // Dynamic 32x32 Windows XP AND/XOR Cursor Sprite BSRAM (preloaded with default_arrow.cur)
    wire               hw_cursor_en = reg_lcdccr[15];
    wire signed [11:0] cur_dx_s0    = $signed({2'b00, eff_px}) - $signed({2'b00, pen_x_pix}) + $signed({7'd0, cur_xhot_pix});
    wire signed [11:0] cur_dy_s0    = $signed({3'b000, eff_py}) - $signed({3'b000, pen_y_pix}) + $signed({7'd0, cur_yhot_pix});
    wire               cur_in_s0    = hw_cursor_en && (cur_dx_s0 >= 12'sd0) && (cur_dx_s0 < 12'sd32) &&
                                                      (cur_dy_s0 >= 12'sd0) && (cur_dy_s0 < 12'sd32);
    wire [6:0]         cur_raddr_s0 = {cur_dy_s0[4:0], cur_dx_s0[4:3]};
    wire [15:0]        cur_word_q;
    wire [15:0]        cur_do_hi_u;

    SDPB #(
        .READ_MODE   (1'b0),
        .BIT_WIDTH_0 (16),
        .BIT_WIDTH_1 (16),
        .BLK_SEL_0   (3'b000),
        .BLK_SEL_1   (3'b000),
        .RESET_MODE  ("SYNC"),
        .INIT_RAM_00 (256'h00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF),
        .INIT_RAM_01 (256'h00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF00FF),
        .INIT_RAM_02 (256'h00FF00FF00CF00FF00FF00FF00DF00FF00FF00FF00FF00FF00FF00FF00FF00FF),
        .INIT_RAM_03 (256'h00FF00FF1EC000FF00FF00FF1CC100FF00FF00FF18C300FF00FF00FF10C700FF),
        .INIT_RAM_04 (256'h00FFE00F1FC000FF00FFC01F1FC000FF00FF803F1FC000FF00FF007F1FC000FF),
        .INIT_RAM_05 (256'h00FF803F19C000FF00FF803F1DC000FF00FF80031FC000FF00FFF0071FC000FF),
        .INIT_RAM_06 (256'h00FF600F00FF00FF00FF600F00DF00FF00FFC01F00CE00FF00FFC01F10C600FF),
        .INIT_RAM_07 (256'h00FF00FF00FF00FF00FF00CF00FF00FF00FF308700FF00FF00FF308700FF00FF)
    ) u_cur_ram (
        .DO      ({cur_do_hi_u, cur_word_q}),
        .CLKA    (clk_cpu),
        .CEA     (cur_we),
        .RESETA  (1'b0),
        .CLKB    (clk_pixel),
        .CEB     (1'b1),
        .RESETB  (1'b0),
        .OCE     (1'b1),
        .BLKSELA (3'b000),
        .BLKSELB (3'b000),
        .ADA     ({3'b000, cur_waddr, 2'b00, 2'b11}),
        .DI      ({16'd0, cur_wdata}),
        .ADB     ({3'b000, cur_raddr_s0, 4'b0000})
    );

    always @(posedge clk_pixel) begin
        pen_x_pix    <= pen_x;
        pen_y_pix    <= pen_y;
        cur_xhot_pix <= cur_xhot;
        cur_yhot_pix <= cur_yhot;

        // Stage 1: SDPB outputs pix_word_q and cur_word_q synchronously on clk_pixel
        px_sub_q1  <= eff_px[1:0];
        en_q1      <= eff_panel_en;
        act_q1     <= pix_active;
        px_q1      <= eff_px;
        py_q1      <= eff_py;
        cur_in_q1  <= cur_in_s0;
        cur_bit_q1 <= 3'd7 - cur_dx_s0[2:0];

        // Stage 2: single-port BSRAM CLUT lookup (for 8bpp), latch RGB565 (for 16bpp) & cursor AND/XOR
        clut_rgb_q2 <= clut_ram[clut_idx_s1];
        rgb565_q2   <= px_sub_q1[0] ? pix_word_q[31:16] : pix_word_q[15:0];
        px_sub_q2   <= px_sub_q1;
        en_q2       <= en_q1;
        act_q2      <= act_q1;
        px_q2       <= px_q1;
        py_q2       <= py_q1;
        cur_and_q2  <= cur_in_q1 ? cur_word_q[cur_bit_q1]               : 1'b1;
        cur_xor_q2  <= cur_in_q1 ? cur_word_q[{1'b1, cur_bit_q1}]       : 1'b0;
    end

    wire [7:0] bg_r = mode_16bpp ? {rgb565_q2[15:11], rgb565_q2[15:13]} : {clut_rgb_q2[17:12], clut_rgb_q2[17:16]};
    wire [7:0] bg_g = mode_16bpp ? {rgb565_q2[10:5],  rgb565_q2[10:9]}  : {clut_rgb_q2[11:6],  clut_rgb_q2[11:10]};
    wire [7:0] bg_b = mode_16bpp ? {rgb565_q2[4:0],   rgb565_q2[4:2]}   : {clut_rgb_q2[5:0],   clut_rgb_q2[5:4]};

    always @(posedge clk_pixel) begin
        if (!act_q2) begin
            out_r <= 8'd0;
            out_g <= 8'd0;
            out_b <= 8'd0;
        end else if (!en_q2) begin
            // Subtle dark-slate Jornada bezel outside 640x240 panel
            out_r <= 8'h10;
            out_g <= 8'h16;
            out_b <= 8'h20;
        end else begin
            case ({cur_and_q2, cur_xor_q2})
                2'b00: begin out_r <= 8'h00; out_g <= 8'h00; out_b <= 8'h00; end // Black border
                2'b01: begin out_r <= 8'hFF; out_g <= 8'hFF; out_b <= 8'hFF; end // White fill
                2'b11: begin out_r <= ~bg_r; out_g <= ~bg_g; out_b <= ~bg_b; end // Invert (I-Beam / Crosshair)
                default: begin out_r <= bg_r; out_g <= bg_g; out_b <= bg_b; end  // Transparent
            endcase
        end
    end

endmodule

`default_nettype wire
