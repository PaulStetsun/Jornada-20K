`default_nettype wire

// Shared 64.8 MHz SDRAM arbiter for Jornada-20K (Tang Nano 20K 8 MiB SDR SDRAM).
// Arbitrates between:
//   1. Periodic Auto-Refresh (~7.5 us interval, 486 cycles @ 64.8 MHz)
//   2. HD64461 LCDC Video Scanline Reader (strict priority over CPU)
//   3. SH-3 CPU (clocked at 21.6 MHz or 32.4 MHz, toggle-handshake CDC)
//
// Word address space: 21-bit word address (2M x 32-bit = 8 MiB):
//   0x000000 .. 0x1DFFFF : 7.5 MiB Main RAM / loaded ROM image
//   0x1E0000 .. 0x1FFFFF : 512 KiB HD64461 Framebuffer (0x780000..0x7FFFFF byte)
module jornada_sdram_arb (
    input  wire        clk_sdram,      // 64.8 MHz
    input  wire        clk_sdram_p,    // 64.8 MHz 180-deg phase
    input  wire        resetn,         // active-low reset in clk_sdram domain

    // CPU port (runs in clk_cpu domain, toggle-handshake)
    input  wire        clk_cpu,
    input  wire        cpu_req,        // level request (held high until cpu_ack)
    input  wire        cpu_wr,
    input  wire [20:0] cpu_waddr,      // 32-bit word address (0..2M-1)
    input  wire [31:0] cpu_wdata,
    input  wire [3:0]  cpu_wstrb,      // active-high byte write enables
    output reg         cpu_ack,        // 1-cycle pulse in clk_cpu domain
    output reg  [31:0] cpu_rdata,

    // Video scanline reader port (runs in clk_sdram domain)
    input  wire        vid_req,        // level: video wants word at vid_waddr
    input  wire [20:0] vid_waddr,
    output reg         vid_valid,      // 1-cycle pulse when vid_rdata valid
    output reg  [31:0] vid_rdata,

    output wire        sdram_init_done,

    // Tang Nano 20K internal SDR SDRAM magic ports
    inout  wire [31:0] IO_sdram_dq,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire        O_sdram_cke,
    output wire        O_sdram_clk,
    output wire [3:0]  O_sdram_dqm
);

    // -------------------------------------------------------------------------
    // 16-entry Dual-Clock Gray-Code Write Buffer FIFO (ported from Next186-Tang-Nano-20K)
    // Allows up to 16 consecutive CPU writes (e.g. ddi_flat.dll RGB565 blits & stack pushes)
    // to complete in 1 clk_cpu cycle while SDRAM drains them in the background.
    // Any CPU read strictly waits until wbuf_empty == 1 (all buffered writes committed
    // to physical SDRAM), guaranteeing 100% read-after-write memory ordering.
    // -------------------------------------------------------------------------
    reg [20:0] wbuf_addr  [0:15];
    reg [31:0] wbuf_din   [0:15];
    reg [3:0]  wbuf_wstrb [0:15];

    reg [4:0]  wbuf_wr_ptr;
    reg [4:0]  wbuf_rd_ptr;

    wire [4:0] wbuf_wr_ptr_gray = wbuf_wr_ptr ^ (wbuf_wr_ptr >> 1);
    wire [4:0] wbuf_rd_ptr_gray = wbuf_rd_ptr ^ (wbuf_rd_ptr >> 1);

    reg [4:0]  wbuf_wr_sync1, wbuf_wr_sync2;
    always @(posedge clk_sdram or negedge resetn) begin
        if (!resetn) begin
            wbuf_wr_sync1 <= 5'd0;
            wbuf_wr_sync2 <= 5'd0;
        end else begin
            wbuf_wr_sync1 <= wbuf_wr_ptr_gray;
            wbuf_wr_sync2 <= wbuf_wr_sync1;
        end
    end
    wire [4:0] wbuf_wr_ptr_sdr;
    assign wbuf_wr_ptr_sdr[4] = wbuf_wr_sync2[4];
    assign wbuf_wr_ptr_sdr[3] = wbuf_wr_sync2[4] ^ wbuf_wr_sync2[3];
    assign wbuf_wr_ptr_sdr[2] = wbuf_wr_sync2[4] ^ wbuf_wr_sync2[3] ^ wbuf_wr_sync2[2];
    assign wbuf_wr_ptr_sdr[1] = wbuf_wr_sync2[4] ^ wbuf_wr_sync2[3] ^ wbuf_wr_sync2[2] ^ wbuf_wr_sync2[1];
    assign wbuf_wr_ptr_sdr[0] = wbuf_wr_sync2[4] ^ wbuf_wr_sync2[3] ^ wbuf_wr_sync2[2] ^ wbuf_wr_sync2[1] ^ wbuf_wr_sync2[0];
    wire       wbuf_avail     = (wbuf_wr_ptr_sdr != wbuf_rd_ptr);

    reg [4:0]  wbuf_rd_sync1, wbuf_rd_sync2;
    reg        init_done_s1, init_done_cpu;
    wire [4:0] wbuf_rd_ptr_cpu;
    assign wbuf_rd_ptr_cpu[4] = wbuf_rd_sync2[4];
    assign wbuf_rd_ptr_cpu[3] = wbuf_rd_sync2[4] ^ wbuf_rd_sync2[3];
    assign wbuf_rd_ptr_cpu[2] = wbuf_rd_sync2[4] ^ wbuf_rd_sync2[3] ^ wbuf_rd_sync2[2];
    assign wbuf_rd_ptr_cpu[1] = wbuf_rd_sync2[4] ^ wbuf_rd_sync2[3] ^ wbuf_rd_sync2[2] ^ wbuf_rd_sync2[1];
    assign wbuf_rd_ptr_cpu[0] = wbuf_rd_sync2[4] ^ wbuf_rd_sync2[3] ^ wbuf_rd_sync2[2] ^ wbuf_rd_sync2[1] ^ wbuf_rd_sync2[0];

    wire [4:0] wbuf_count = wbuf_wr_ptr - wbuf_rd_ptr_cpu;
    wire       wbuf_full  = (wbuf_count >= 5'd14);
    wire       wbuf_empty = (wbuf_count == 5'd0);

    // -------------------------------------------------------------------------
    // CPU <-> SDRAM toggle handshake (clean across 21.6 <-> 64.8 MHz)
    // -------------------------------------------------------------------------
    reg        cpu_req_q;
    reg        read_wait_wbuf;
    reg        cpu_tog;
    reg        cpu_wr_lat;
    reg [20:0] cpu_waddr_lat;
    reg [31:0] cpu_wdata_lat;
    reg [3:0]  cpu_wstrb_lat;

    reg        ack_tog_sdram;
    reg        ack_tog_s1, ack_tog_s2, ack_tog_prev;
    reg [31:0] cpu_rdata_sdram;
    reg [31:0] cpu_line_sdram [0:3];
    reg [1:0]  cpu_burst_idx;

    // 4-word (16-byte) CPU cache-line read prefetch buffer (3 of 4 cache-miss words hit in 1 cycle!)
    reg        rbuf_valid;
    reg [18:0] rbuf_tag;
    reg [31:0] rbuf_data [0:3];

    always @(posedge clk_cpu or negedge resetn) begin
        if (!resetn) begin
            wbuf_wr_ptr    <= 5'd0;
            wbuf_rd_sync1  <= 5'd0;
            wbuf_rd_sync2  <= 5'd0;
            init_done_s1   <= 1'b0;
            init_done_cpu  <= 1'b0;
            cpu_req_q      <= 1'b0;
            read_wait_wbuf <= 1'b0;
            cpu_tog        <= 1'b0;
            cpu_wr_lat     <= 1'b0;
            cpu_waddr_lat  <= 21'd0;
            cpu_wdata_lat  <= 32'd0;
            cpu_wstrb_lat  <= 4'd0;
            ack_tog_s1     <= 1'b0;
            ack_tog_s2     <= 1'b0;
            ack_tog_prev   <= 1'b0;
            cpu_ack        <= 1'b0;
            cpu_rdata      <= 32'd0;
            rbuf_valid     <= 1'b0;
            rbuf_tag       <= 19'd0;
            rbuf_data[0]   <= 32'd0;
            rbuf_data[1]   <= 32'd0;
            rbuf_data[2]   <= 32'd0;
            rbuf_data[3]   <= 32'd0;
        end else begin
            wbuf_rd_sync1 <= wbuf_rd_ptr_gray;
            wbuf_rd_sync2 <= wbuf_rd_sync1;
            init_done_s1  <= init_done_q;
            init_done_cpu <= init_done_s1;

            ack_tog_s1   <= ack_tog_sdram;
            ack_tog_s2   <= ack_tog_s1;
            ack_tog_prev <= ack_tog_s2;

            cpu_ack <= 1'b0;
            if (read_wait_wbuf) begin
                if (wbuf_empty && init_done_cpu) begin
                    read_wait_wbuf <= 1'b0;
                    cpu_req_q      <= 1'b1;
                    cpu_tog        <= ~cpu_tog;
                    cpu_wr_lat     <= 1'b0;
                end
            end else if (cpu_req && !cpu_req_q && !cpu_ack) begin
                if (cpu_wr) begin
                    rbuf_valid <= 1'b0; // strictly invalidate line prefetch buffer on any write
                    if (init_done_cpu && !wbuf_full) begin
                        wbuf_addr[wbuf_wr_ptr[3:0]]  <= cpu_waddr;
                        wbuf_din[wbuf_wr_ptr[3:0]]   <= cpu_wdata;
                        wbuf_wstrb[wbuf_wr_ptr[3:0]] <= cpu_wstrb;
                        wbuf_wr_ptr                  <= wbuf_wr_ptr + 5'd1;
                        cpu_ack                      <= 1'b1;
                    end
                end else if (init_done_cpu && wbuf_empty && rbuf_valid && (cpu_waddr[20:2] == rbuf_tag)) begin
                    // Instant 1-cycle cache-line prefetch hit!
                    cpu_rdata <= rbuf_data[cpu_waddr[1:0]];
                    cpu_ack   <= 1'b1;
                end else begin
                    cpu_waddr_lat <= cpu_waddr;
                    cpu_wdata_lat <= cpu_wdata;
                    cpu_wstrb_lat <= 4'd0;
                    if (init_done_cpu && wbuf_empty) begin
                        cpu_req_q  <= 1'b1;
                        cpu_tog    <= ~cpu_tog;
                        cpu_wr_lat <= 1'b0;
                    end else begin
                        read_wait_wbuf <= 1'b1;
                    end
                end
            end else if (cpu_req_q && (ack_tog_s2 != ack_tog_prev)) begin
                cpu_req_q <= 1'b0;
                cpu_ack   <= 1'b1;
                if (cpu_waddr_lat < 21'h1E0000) begin
                    rbuf_data[0] <= cpu_line_sdram[0];
                    rbuf_data[1] <= cpu_line_sdram[1];
                    rbuf_data[2] <= cpu_line_sdram[2];
                    rbuf_data[3] <= cpu_line_sdram[3];
                    rbuf_tag     <= cpu_waddr_lat[20:2];
                    rbuf_valid   <= 1'b1;
                    cpu_rdata    <= cpu_line_sdram[cpu_waddr_lat[1:0]];
                end else begin
                    cpu_rdata    <= cpu_rdata_sdram;
                end
            end
        end
    end

    // Sync cpu_tog into clk_sdram domain
    reg cpu_tog_s1, cpu_tog_s2, cpu_tog_prev;
    reg cpu_pending;
    always @(posedge clk_sdram or negedge resetn) begin
        if (!resetn) begin
            cpu_tog_s1   <= 1'b0;
            cpu_tog_s2   <= 1'b0;
            cpu_tog_prev <= 1'b0;
            cpu_pending  <= 1'b0;
        end else begin
            cpu_tog_s1   <= cpu_tog;
            cpu_tog_s2   <= cpu_tog_s1;
            cpu_tog_prev <= cpu_tog_s2;
            if (cpu_tog_s2 != cpu_tog_prev)
                cpu_pending <= 1'b1;
            else if (cpu_done_sdram)
                cpu_pending <= 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // Auto-refresh timer (~7.5 us @ 64.8 MHz = 486 cycles)
    // -------------------------------------------------------------------------
    reg [8:0] ref_cnt;
    reg       ref_pending;
    reg       ref_ack;
    always @(posedge clk_sdram or negedge resetn) begin
        if (!resetn) begin
            ref_cnt     <= 9'd0;
            ref_pending <= 1'b0;
        end else begin
            if (ref_cnt == 9'd485) begin
                ref_cnt     <= 9'd0;
                ref_pending <= 1'b1;
            end else begin
                ref_cnt <= ref_cnt + 9'd1;
                if (ref_ack)
                    ref_pending <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // sdram32 instance
    // -------------------------------------------------------------------------
    reg         sdr_rd, sdr_rd_burst, sdr_rd_burst4, sdr_wr, sdr_ref;
    reg  [22:0] sdr_addr;
    reg  [31:0] sdr_din;
    reg  [3:0]  sdr_dqm;
    wire [31:0] sdr_dout;
    wire        sdr_data_ready;
    wire        sdr_busy;

    sdram32 #(
        .FREQ(64_800_000)
    ) u_sdram32 (
        .SDRAM_DQ   (IO_sdram_dq),
        .SDRAM_A    (O_sdram_addr),
        .SDRAM_BA   (O_sdram_ba),
        .SDRAM_nCS  (O_sdram_cs_n),
        .SDRAM_nWE  (O_sdram_wen_n),
        .SDRAM_nRAS (O_sdram_ras_n),
        .SDRAM_nCAS (O_sdram_cas_n),
        .SDRAM_CLK  (O_sdram_clk),
        .SDRAM_CKE  (O_sdram_cke),
        .SDRAM_DQM  (O_sdram_dqm),

        .clk        (clk_sdram),
        .clk_sdram  (clk_sdram_p),
        .resetn     (resetn),
        .rd         (sdr_rd),
        .rd_burst   (sdr_rd_burst),
        .rd_burst4  (sdr_rd_burst4),
        .wr         (sdr_wr),
        .refresh    (sdr_ref),
        .addr       (sdr_addr),
        .din        (sdr_din),
        .dqm_in     (sdr_dqm),
        .dout       (sdr_dout),
        .data_ready (sdr_data_ready),
        .busy       (sdr_busy)
    );

    reg init_done_q;
    assign sdram_init_done = init_done_q;

    // -------------------------------------------------------------------------
    // Arbiter FSM
    // -------------------------------------------------------------------------
    localparam [2:0]
        ARB_INIT    = 3'd0,
        ARB_IDLE    = 3'd1,
        ARB_REF     = 3'd2,
        ARB_VID_RD  = 3'd3,
        ARB_CPU_RD  = 3'd4,
        ARB_CPU_WR  = 3'd5,
        ARB_WBUF_WR = 3'd6,
        ARB_CPU_RD4 = 3'd7;

    reg [2:0] arb_state;
    reg       cpu_done_sdram;

    always @(posedge clk_sdram or negedge resetn) begin
        if (!resetn) begin
            arb_state       <= ARB_INIT;
            init_done_q     <= 1'b0;
            wbuf_rd_ptr     <= 5'd0;
            sdr_rd          <= 1'b0;
            sdr_rd_burst    <= 1'b0;
            sdr_rd_burst4   <= 1'b0;
            sdr_wr          <= 1'b0;
            sdr_ref         <= 1'b0;
            sdr_addr        <= 23'd0;
            sdr_din         <= 32'd0;
            sdr_dqm         <= 4'b0000;
            ref_ack         <= 1'b0;
            vid_valid       <= 1'b0;
            vid_rdata       <= 32'd0;
            cpu_done_sdram  <= 1'b0;
            ack_tog_sdram   <= 1'b0;
            cpu_rdata_sdram <= 32'd0;
            cpu_burst_idx   <= 2'd0;
            cpu_line_sdram[0] <= 32'd0;
            cpu_line_sdram[1] <= 32'd0;
            cpu_line_sdram[2] <= 32'd0;
            cpu_line_sdram[3] <= 32'd0;
        end else begin
            sdr_rd         <= 1'b0;
            sdr_rd_burst   <= 1'b0;
            sdr_rd_burst4  <= 1'b0;
            sdr_wr         <= 1'b0;
            sdr_ref        <= 1'b0;
            ref_ack        <= 1'b0;
            vid_valid      <= 1'b0;
            cpu_done_sdram <= 1'b0;

            case (arb_state)
                ARB_INIT: begin
                    if (!sdr_busy) begin
                        init_done_q <= 1'b1;
                        arb_state   <= ARB_IDLE;
                    end
                end

                ARB_IDLE: begin
                    if (!sdr_busy) begin
                        if (ref_pending) begin
                            sdr_ref   <= 1'b1;
                            ref_ack   <= 1'b1;
                            arb_state <= ARB_REF;
                        end else if (vid_req) begin
                            if (vid_waddr[2:0] == 3'b000)
                                sdr_rd_burst <= 1'b1;
                            else
                                sdr_rd       <= 1'b1;
                            sdr_addr  <= {2'b00, vid_waddr};
                            sdr_dqm   <= 4'b0000;
                            arb_state <= ARB_VID_RD;
                        end else if (wbuf_avail) begin
                            sdr_addr  <= {2'b00, wbuf_addr[wbuf_rd_ptr[3:0]]};
                            sdr_din   <= wbuf_din[wbuf_rd_ptr[3:0]];
                            sdr_dqm   <= ~wbuf_wstrb[wbuf_rd_ptr[3:0]];
                            sdr_wr    <= 1'b1;
                            arb_state <= ARB_WBUF_WR;
                        end else if (cpu_pending && !cpu_done_sdram) begin
                            if (cpu_wr_lat) begin
                                sdr_addr  <= {2'b00, cpu_waddr_lat};
                                sdr_wr    <= 1'b1;
                                sdr_din   <= cpu_wdata_lat;
                                sdr_dqm   <= ~cpu_wstrb_lat;
                                arb_state <= ARB_CPU_WR;
                            end else if (cpu_waddr_lat < 21'h1E0000) begin
                                sdr_addr      <= {2'b00, cpu_waddr_lat[20:2], 2'b00};
                                sdr_rd_burst4 <= 1'b1;
                                sdr_dqm       <= 4'b0000;
                                cpu_burst_idx <= 2'd0;
                                arb_state     <= ARB_CPU_RD4;
                            end else begin
                                sdr_addr  <= {2'b00, cpu_waddr_lat};
                                sdr_rd    <= 1'b1;
                                sdr_dqm   <= 4'b0000;
                                arb_state <= ARB_CPU_RD;
                            end
                        end
                    end
                end

                ARB_REF: begin
                    if (!sdr_busy && !sdr_ref)
                        arb_state <= ARB_IDLE;
                end

                ARB_VID_RD: begin
                    if (sdr_data_ready) begin
                        vid_rdata <= sdr_dout;
                        vid_valid <= 1'b1;
                    end
                    if (!sdr_busy && !sdr_rd && !sdr_rd_burst)
                        arb_state <= ARB_IDLE;
                end

                ARB_CPU_RD: begin
                    if (sdr_data_ready) begin
                        cpu_rdata_sdram <= sdr_dout;
                        cpu_done_sdram  <= 1'b1;
                        ack_tog_sdram   <= ~ack_tog_sdram;
                    end
                    if (!sdr_busy && !sdr_rd)
                        arb_state <= ARB_IDLE;
                end

                ARB_CPU_WR: begin
                    if (!sdr_busy && !sdr_wr) begin
                        cpu_done_sdram <= 1'b1;
                        ack_tog_sdram  <= ~ack_tog_sdram;
                        arb_state      <= ARB_IDLE;
                    end
                end

                ARB_WBUF_WR: begin
                    if (!sdr_busy && !sdr_wr) begin
                        wbuf_rd_ptr <= wbuf_rd_ptr + 5'd1;
                        arb_state   <= ARB_IDLE;
                    end
                end

                ARB_CPU_RD4: begin
                    if (sdr_data_ready) begin
                        cpu_line_sdram[cpu_burst_idx] <= sdr_dout;
                        cpu_burst_idx                 <= cpu_burst_idx + 2'd1;
                    end
                    if (!sdr_busy && !sdr_rd_burst4) begin
                        cpu_done_sdram <= 1'b1;
                        ack_tog_sdram  <= ~ack_tog_sdram;
                        arb_state      <= ARB_IDLE;
                    end
                end

                default: arb_state <= ARB_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
