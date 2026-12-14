// SH-3 memory-mapped sector device using MiSTle FPGA Companion SDC target.
//
// Register window: P2 alias 0xA4000200..0xA400021F
//   +0x00 CMD / STATUS   write: 1=read sector, 2=write sector, 3=reset
//   +0x04 DRIVE          bit 0 selects secondary image
//   +0x08..0x14 LBA      little-endian byte registers
//   +0x18 SECTOR_COUNT
//   +0x1C DATA           byte/word/long FIFO port (512-byte sector)
//
// Four Gowin 256x8 BSRAM banks hold a 512-byte sector using 128 addresses
// per bank. The BSC adds one wait state for this synchronous RAM aperture.
// The Companion owns the card/file system and exchanges sectors over SPI
// target 3; the onboard SD socket is a separate future native-SD interface.
module sh7709s_companion_sdc (
    input  wire        i_CLK,
    input  wire        i_RESET,
    input  wire        i_CEN,

    input  wire        i_REG_STB,
    input  wire        i_REG_WE,
    input  wire [1:0]  i_REG_SIZE,
    input  wire [7:0]  i_REG_ADDR,
    input  wire [31:0] i_REG_WDATA,
    output reg  [31:0] o_REG_RDATA,

    input  wire        i_SPI_CS_N,
    input  wire        i_SPI_STROBE,
    input  wire        i_SPI_START,
    input  wire [7:0]  i_SPI_DATA,
    output reg  [7:0]  o_SPI_DATA,
    output reg         o_SPI_IRQ_N
);
    reg        busy;
    reg        drq;
    reg        error;
    reg        is_write;
    reg        select_drive;
    reg        pending_request;
    reg [31:0] lba;
    reg [7:0]  sector_count;
    reg [8:0]  data_ptr;
    reg [8:0]  data_read_ptr;

    reg [7:0] spi_command;
    reg [7:0] spi_subcommand;
    reg [7:0] spi_image_id;
    reg [9:0] spi_count;
    reg [8:0] spi_ptr;
    reg       spi_read_active;

    reg [7:0] ram0_ad, ram1_ad, ram2_ad, ram3_ad;
    reg [7:0] ram0_din, ram1_din, ram2_din, ram3_din;
    reg       ram0_wre, ram1_wre, ram2_wre, ram3_wre;
    wire [7:0] ram0_q, ram1_q, ram2_q, ram3_q;
    reg [8:0] ram_read_ptr;
    reg [8:0] write_ptr;
    integer lane;

    function [2:0] access_bytes;
        input [1:0] size;
        begin
            case (size)
                2'd0: access_bytes = 3'd1;
                2'd1: access_bytes = 3'd2;
                default: access_bytes = 3'd4;
            endcase
        end
    endfunction

    // The SH-3 system is configured big-endian. The FIFO receives the
    // addressed word in right-justified bus form; the lowest sector address
    // corresponds to the most-significant byte of a longword.
    function [7:0] cpu_fifo_byte;
        input [1:0] size;
        input integer byte_lane;
        input [31:0] data;
        begin
            case (size)
                2'd0: cpu_fifo_byte = data[7:0];
                2'd1: cpu_fifo_byte = (byte_lane == 0) ? data[15:8] : data[7:0];
                default: cpu_fifo_byte = data[(3-byte_lane)*8 +: 8];
            endcase
        end
    endfunction

    function [7:0] bank_read_address;
        input [8:0] base;
        input [1:0] bank;
        reg [1:0] delta;
        reg [8:0] position;
        begin
            delta = bank - base[1:0];
            position = base + {7'd0, delta};
            bank_read_address = {1'b0, position[8:2]};
        end
    endfunction

    function [7:0] select_bank_byte;
        input [1:0] bank;
        input [7:0] q0;
        input [7:0] q1;
        input [7:0] q2;
        input [7:0] q3;
        begin
            case (bank)
                2'd0: select_bank_byte = q0;
                2'd1: select_bank_byte = q1;
                2'd2: select_bank_byte = q2;
                default: select_bank_byte = q3;
            endcase
        end
    endfunction

    // Read addresses advance independently per bank so unaligned 1/2/4
    // byte accesses can cross a 32-bit RAM word boundary without losing data.
    always @* begin
        write_ptr = data_ptr; // temporary lane address; no inferred latch
        ram_read_ptr = spi_read_active ? spi_ptr :
                       ((i_REG_STB && !i_REG_WE && i_REG_ADDR == 8'h1C)
                        ? data_ptr : data_read_ptr);
        ram0_ad = bank_read_address(ram_read_ptr, 2'd0);
        ram1_ad = bank_read_address(ram_read_ptr, 2'd1);
        ram2_ad = bank_read_address(ram_read_ptr, 2'd2);
        ram3_ad = bank_read_address(ram_read_ptr, 2'd3);
        ram0_din = 8'h00;
        ram1_din = 8'h00;
        ram2_din = 8'h00;
        ram3_din = 8'h00;
        ram0_wre = 1'b0;
        ram1_wre = 1'b0;
        ram2_wre = 1'b0;
        ram3_wre = 1'b0;

        // Companion-to-FPGA writes: one byte per SPI payload.
        if (i_SPI_STROBE && !i_SPI_START &&
            ((spi_command == 8'h08 && spi_subcommand == 8'h02 && spi_count >= 10'd2) ||
             (spi_command == 8'h05 && spi_count >= 10'd4 && spi_count < 10'd516))) begin
            case (spi_ptr[1:0])
                2'd0: begin ram0_ad = {1'b0, spi_ptr[8:2]}; ram0_din = i_SPI_DATA; ram0_wre = 1'b1; end
                2'd1: begin ram1_ad = {1'b0, spi_ptr[8:2]}; ram1_din = i_SPI_DATA; ram1_wre = 1'b1; end
                2'd2: begin ram2_ad = {1'b0, spi_ptr[8:2]}; ram2_din = i_SPI_DATA; ram2_wre = 1'b1; end
                2'd3: begin ram3_ad = {1'b0, spi_ptr[8:2]}; ram3_din = i_SPI_DATA; ram3_wre = 1'b1; end
            endcase
        end else if (i_REG_STB && i_REG_WE && i_REG_ADDR == 8'h1C) begin
            // CPU-to-FPGA writes: one bank write per byte lane.
            for (lane = 0; lane < 4; lane = lane + 1) begin
                if (lane < access_bytes(i_REG_SIZE)) begin
                    write_ptr = data_ptr + lane;
                    case (write_ptr[1:0])
                        2'd0: begin
                            ram0_ad = {1'b0, write_ptr[8:2]};
                            ram0_din = cpu_fifo_byte(i_REG_SIZE, lane, i_REG_WDATA);
                            ram0_wre = 1'b1;
                        end
                        2'd1: begin
                            ram1_ad = {1'b0, write_ptr[8:2]};
                            ram1_din = cpu_fifo_byte(i_REG_SIZE, lane, i_REG_WDATA);
                            ram1_wre = 1'b1;
                        end
                        2'd2: begin
                            ram2_ad = {1'b0, write_ptr[8:2]};
                            ram2_din = cpu_fifo_byte(i_REG_SIZE, lane, i_REG_WDATA);
                            ram2_wre = 1'b1;
                        end
                        2'd3: begin
                            ram3_ad = {1'b0, write_ptr[8:2]};
                            ram3_din = cpu_fifo_byte(i_REG_SIZE, lane, i_REG_WDATA);
                            ram3_wre = 1'b1;
                        end
                    endcase
                end
            end
        end
    end

    Gowin_SP_256x8 u_sector_bank0 (
        .dout(ram0_q), .clk(i_CLK), .oce(1'b1), .ce(1'b1),
        .reset(i_RESET), .wre(ram0_wre), .ad(ram0_ad), .din(ram0_din)
    );
    Gowin_SP_256x8 u_sector_bank1 (
        .dout(ram1_q), .clk(i_CLK), .oce(1'b1), .ce(1'b1),
        .reset(i_RESET), .wre(ram1_wre), .ad(ram1_ad), .din(ram1_din)
    );
    Gowin_SP_256x8 u_sector_bank2 (
        .dout(ram2_q), .clk(i_CLK), .oce(1'b1), .ce(1'b1),
        .reset(i_RESET), .wre(ram2_wre), .ad(ram2_ad), .din(ram2_din)
    );
    Gowin_SP_256x8 u_sector_bank3 (
        .dout(ram3_q), .clk(i_CLK), .oce(1'b1), .ce(1'b1),
        .reset(i_RESET), .wre(ram3_wre), .ad(ram3_ad), .din(ram3_din)
    );

    wire [7:0] sector_byte0 =
        select_bank_byte(data_read_ptr[1:0], ram0_q, ram1_q, ram2_q, ram3_q);
    wire [7:0] sector_byte1 =
        select_bank_byte(data_read_ptr[1:0] + 2'd1, ram0_q, ram1_q, ram2_q, ram3_q);
    wire [7:0] sector_byte2 =
        select_bank_byte(data_read_ptr[1:0] + 2'd2, ram0_q, ram1_q, ram2_q, ram3_q);
    wire [7:0] sector_byte3 =
        select_bank_byte(data_read_ptr[1:0] + 2'd3, ram0_q, ram1_q, ram2_q, ram3_q);
    wire [31:0] sector_read_data = {sector_byte0, sector_byte1,
                                    sector_byte2, sector_byte3};
    wire [7:0] spi_read_byte =
        select_bank_byte(spi_ptr[1:0], ram0_q, ram1_q, ram2_q, ram3_q);

    always @* begin
        o_REG_RDATA = 32'h0000_0000;
        case (i_REG_ADDR)
            8'h00: o_REG_RDATA = {24'd0, 3'b000, pending_request,
                                  is_write, error, drq, busy};
            8'h04: o_REG_RDATA = {31'd0, select_drive};
            8'h08: o_REG_RDATA = {24'd0, lba[7:0]};
            8'h0C: o_REG_RDATA = {24'd0, lba[15:8]};
            8'h10: o_REG_RDATA = {24'd0, lba[23:16]};
            8'h14: o_REG_RDATA = {24'd0, lba[31:24]};
            8'h18: o_REG_RDATA = {24'd0, sector_count};
            8'h1C: begin
                case (i_REG_SIZE)
                    2'd0: o_REG_RDATA = {24'd0, sector_byte0};
                    2'd1: o_REG_RDATA = {16'd0, sector_byte0, sector_byte1};
                    default: o_REG_RDATA = sector_read_data;
                endcase
            end
            default: o_REG_RDATA = 32'h0000_0000;
        endcase
    end

    always @(posedge i_CLK) begin
        if (i_RESET) begin
            busy            <= 1'b0;
            drq             <= 1'b0;
            error           <= 1'b0;
            is_write        <= 1'b0;
            select_drive    <= 1'b0;
            pending_request <= 1'b0;
            lba             <= 32'd0;
            sector_count    <= 8'd1;
            data_ptr        <= 9'd0;
            data_read_ptr   <= 9'd0;
            spi_command     <= 8'd0;
            spi_subcommand  <= 8'd0;
            spi_image_id    <= 8'd0;
            spi_count       <= 10'd0;
            spi_ptr         <= 9'd0;
            spi_read_active <= 1'b0;
            o_SPI_DATA      <= 8'h00;
            o_SPI_IRQ_N     <= 1'b1;
        end else if (i_CEN) begin
            if (i_SPI_CS_N)
                spi_read_active <= 1'b0;

            if (i_REG_STB && i_REG_WE) begin
                case (i_REG_ADDR)
                    8'h00: begin
                        case (i_REG_WDATA[7:0])
                            8'h01: begin
                                busy <= 1'b1; drq <= 1'b0; error <= 1'b0;
                                is_write <= 1'b0; pending_request <= 1'b1;
                                data_ptr <= 9'd0; o_SPI_IRQ_N <= 1'b0;
                            end
                            8'h02: begin
                                busy <= 1'b1; drq <= 1'b0; error <= 1'b0;
                                is_write <= 1'b1; pending_request <= 1'b1;
                                data_ptr <= 9'd0; o_SPI_IRQ_N <= 1'b0;
                            end
                            8'h03: begin
                                busy <= 1'b0; drq <= 1'b0; error <= 1'b0;
                                is_write <= 1'b0; pending_request <= 1'b0;
                                data_ptr <= 9'd0; o_SPI_IRQ_N <= 1'b1;
                            end
                            default: ;
                        endcase
                    end
                    8'h04: select_drive <= i_REG_WDATA[0];
                    8'h08: lba[7:0] <= i_REG_WDATA[7:0];
                    8'h0C: lba[15:8] <= i_REG_WDATA[7:0];
                    8'h10: lba[23:16] <= i_REG_WDATA[7:0];
                    8'h14: lba[31:24] <= i_REG_WDATA[7:0];
                    8'h18: sector_count <= i_REG_WDATA[7:0];
                    8'h1C: data_ptr <= data_ptr + access_bytes(i_REG_SIZE);
                    default: ;
                endcase
            end else if (i_REG_STB && !i_REG_WE && i_REG_ADDR == 8'h1C) begin
                data_read_ptr <= data_ptr;
                data_ptr <= data_ptr + access_bytes(i_REG_SIZE);
            end

            if (i_SPI_STROBE) begin
                if (i_SPI_START) begin
                    spi_command <= i_SPI_DATA;
                    spi_count   <= 10'd0;
                    spi_ptr     <= 9'd0;
                    spi_read_active <= (i_SPI_DATA == 8'h03);
                    case (i_SPI_DATA)
                        8'h01: o_SPI_DATA <= 8'h80;
                        8'h08: o_SPI_DATA <= 8'h80;
                        default: o_SPI_DATA <= 8'h00;
                    endcase
                end else begin
                    spi_count <= spi_count + 10'd1;
                    case (spi_command)
                        8'h01: begin
                            case (spi_count)
                                10'd0: o_SPI_DATA <= pending_request ?
                                    {is_write, 5'b00000, select_drive ? 2'b10 : 2'b01} : 8'h00;
                                10'd1: o_SPI_DATA <= lba[31:24];
                                10'd2: o_SPI_DATA <= lba[23:16];
                                10'd3: o_SPI_DATA <= lba[15:8];
                                10'd4: begin
                                    o_SPI_DATA <= lba[7:0];
                                    o_SPI_IRQ_N <= 1'b1;
                                end
                                default: o_SPI_DATA <= 8'h00;
                            endcase
                        end
                        8'h08: begin
                            if (spi_count == 10'd0) begin
                                spi_subcommand <= i_SPI_DATA;
                                o_SPI_DATA <= 8'h80;
                            end else if (spi_count == 10'd1) begin
                                spi_image_id <= i_SPI_DATA;
                                o_SPI_DATA <= 8'h80;
                                spi_ptr <= 9'd0;
                                if (spi_subcommand == 8'hEE) begin
                                    busy <= 1'b0; drq <= 1'b0; error <= 1'b1;
                                    pending_request <= 1'b0; o_SPI_IRQ_N <= 1'b1;
                                end
                            end else if (spi_subcommand == 8'h00) begin
                                // Companion image probe/readiness handshake,
                                // matching the Next186 SDC controller.
                                case (spi_count)
                                    10'd2: o_SPI_DATA <= 8'h80;
                                    10'd3: o_SPI_DATA <= 8'h00;
                                    10'd4: o_SPI_DATA <= 8'h01;
                                    default: o_SPI_DATA <= 8'h00;
                                endcase
                            end else if (spi_subcommand == 8'h02) begin
                                o_SPI_DATA <= 8'h00;
                                spi_ptr <= spi_ptr + 9'd1;
                                if (spi_ptr == 9'd511) begin
                                    busy <= 1'b0; drq <= 1'b1;
                                    pending_request <= 1'b0; data_ptr <= 9'd0;
                                    o_SPI_IRQ_N <= 1'b1;
                                end
                            end else begin
                                o_SPI_DATA <= 8'h00;
                            end
                        end
                        8'h03: begin
                            if (spi_count < 10'd4) begin
                                o_SPI_DATA <= 8'h00;
                                spi_ptr <= 9'd0;
                            end else if (spi_count == 10'd4) begin
                                o_SPI_DATA <= 8'h00;
                            end else if (spi_count < 10'd517) begin
                                o_SPI_DATA <= spi_read_byte;
                                spi_ptr <= spi_ptr + 9'd1;
                                if (spi_count == 10'd516) begin
                                    busy <= 1'b0; drq <= 1'b1;
                                    pending_request <= 1'b0; o_SPI_IRQ_N <= 1'b1;
                                end
                            end else begin
                                o_SPI_DATA <= 8'h00;
                            end
                        end
                        8'h05: begin
                            if (spi_count < 10'd4) begin
                                o_SPI_DATA <= 8'h00;
                                spi_ptr <= 9'd0;
                            end else if (spi_count < 10'd516) begin
                                spi_ptr <= spi_ptr + 9'd1;
                                o_SPI_DATA <= 8'h00;
                                if (spi_ptr == 9'd511) begin
                                    busy <= 1'b0; drq <= 1'b1;
                                    pending_request <= 1'b0; data_ptr <= 9'd0;
                                    o_SPI_IRQ_N <= 1'b1;
                                end
                            end else begin
                                o_SPI_DATA <= 8'h00;
                            end
                        end
                        default: o_SPI_DATA <= 8'h00;
                    endcase
                end
            end
        end
    end

    wire unused_image_id = ^spi_image_id;
endmodule
