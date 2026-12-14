// SH-3 memory-mapped sector device using the MiSTle FPGA Companion SDC target.
//
// Register window: P2 alias 0xA4000200..0xA400021F
//   +0x00 CMD / STATUS   write: 1=read sector, 2=write sector, 3=reset
//   +0x04 DRIVE          bit 0 selects secondary image
//   +0x08..0x14 LBA      little-endian byte registers
//   +0x18 SECTOR_COUNT
//   +0x1C DATA           byte/word/long FIFO port (512-byte sector)
//
// The 512-byte buffer is a small local RAM. The Companion owns the actual
// card/file system and exchanges sectors over SPI target 3. This is not an
// SD-card electrical SPI host; the onboard SD socket remains a separate
// physical interface for a future native SD driver.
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

    reg [7:0] sector_mem [0:511];

    reg [7:0] spi_command;
    reg [7:0] spi_subcommand;
    reg [7:0] spi_image_id;
    reg [9:0] spi_count;
    reg [8:0] spi_ptr;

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
                o_REG_RDATA[7:0]   = sector_mem[data_ptr];
                o_REG_RDATA[15:8]  = sector_mem[(data_ptr + 9'd1) & 9'h1FF];
                o_REG_RDATA[23:16] = sector_mem[(data_ptr + 9'd2) & 9'h1FF];
                o_REG_RDATA[31:24] = sector_mem[(data_ptr + 9'd3) & 9'h1FF];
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
            spi_command     <= 8'd0;
            spi_subcommand  <= 8'd0;
            spi_image_id    <= 8'd0;
            spi_count       <= 10'd0;
            spi_ptr         <= 9'd0;
            o_SPI_DATA      <= 8'h00;
            o_SPI_IRQ_N     <= 1'b1;
        end else if (i_CEN) begin
            // SH-3 register interface. The bus bridge has already right-
            // justified byte/word payloads in i_REG_WDATA.
            if (i_REG_STB && i_REG_WE) begin
                case (i_REG_ADDR)
                    8'h00: begin
                        case (i_REG_WDATA[7:0])
                            8'h01: begin
                                busy            <= 1'b1;
                                drq             <= 1'b0;
                                error           <= 1'b0;
                                is_write        <= 1'b0;
                                pending_request <= 1'b1;
                                data_ptr        <= 9'd0;
                                o_SPI_IRQ_N     <= 1'b0;
                            end
                            8'h02: begin
                                busy            <= 1'b1;
                                drq             <= 1'b0;
                                error           <= 1'b0;
                                is_write        <= 1'b1;
                                pending_request <= 1'b1;
                                data_ptr        <= 9'd0;
                                o_SPI_IRQ_N     <= 1'b0;
                            end
                            8'h03: begin
                                busy            <= 1'b0;
                                drq             <= 1'b0;
                                error           <= 1'b0;
                                is_write        <= 1'b0;
                                pending_request <= 1'b0;
                                data_ptr        <= 9'd0;
                                o_SPI_IRQ_N     <= 1'b1;
                            end
                            default: ;
                        endcase
                    end
                    8'h04: select_drive <= i_REG_WDATA[0];
                    8'h08: lba[7:0]     <= i_REG_WDATA[7:0];
                    8'h0C: lba[15:8]    <= i_REG_WDATA[7:0];
                    8'h10: lba[23:16]   <= i_REG_WDATA[7:0];
                    8'h14: lba[31:24]   <= i_REG_WDATA[7:0];
                    8'h18: sector_count <= i_REG_WDATA[7:0];
                    8'h1C: begin
                        for (lane = 0; lane < 4; lane = lane + 1)
                            if (lane < access_bytes(i_REG_SIZE))
                                sector_mem[(data_ptr + lane) & 9'h1FF] <=
                                    i_REG_WDATA[lane*8 +: 8];
                        data_ptr <= data_ptr + access_bytes(i_REG_SIZE);
                    end
                    default: ;
                endcase
            end else if (i_REG_STB && !i_REG_WE && i_REG_ADDR == 8'h1C) begin
                data_ptr <= data_ptr + access_bytes(i_REG_SIZE);
            end

            // FPGA Companion SDC target 3 packet parser. Target select byte
            // is consumed by mcu_spi; this block receives command/payload.
            if (i_SPI_STROBE) begin
                if (i_SPI_START) begin
                    spi_command <= i_SPI_DATA;
                    spi_count   <= 10'd0;
                    spi_ptr     <= 9'd0;
                    case (i_SPI_DATA)
                        8'h01: o_SPI_DATA <= 8'h80; // SDC status
                        8'h08: o_SPI_DATA <= 8'h80; // image/sector transfer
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
                                    o_SPI_DATA  <= lba[7:0];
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
                                    busy <= 1'b0;
                                    drq <= 1'b0;
                                    error <= 1'b1;
                                    pending_request <= 1'b0;
                                    o_SPI_IRQ_N <= 1'b1;
                                end
                            end else if (spi_subcommand == 8'h02) begin
                                sector_mem[spi_ptr] <= i_SPI_DATA;
                                o_SPI_DATA <= 8'h00;
                                spi_ptr <= spi_ptr + 9'd1;
                                if (spi_ptr == 9'd511) begin
                                    busy <= 1'b0;
                                    drq <= 1'b1;
                                    pending_request <= 1'b0;
                                    data_ptr <= 9'd0;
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
                                o_SPI_DATA <= sector_mem[spi_ptr];
                                spi_ptr <= spi_ptr + 9'd1;
                                if (spi_count == 10'd516) begin
                                    busy <= 1'b0;
                                    drq <= 1'b1;
                                    pending_request <= 1'b0;
                                    o_SPI_IRQ_N <= 1'b1;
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
                                sector_mem[spi_ptr] <= i_SPI_DATA;
                                spi_ptr <= spi_ptr + 9'd1;
                                o_SPI_DATA <= 8'h00;
                                if (spi_ptr == 9'd511) begin
                                    busy <= 1'b0;
                                    drq <= 1'b1;
                                    pending_request <= 1'b0;
                                    data_ptr <= 9'd0;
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

    // spi_image_id is part of the companion protocol state. Keep it visible
    // to synthesis as a used status bit rather than a floating debug field.
    wire unused_image_id = ^spi_image_id;
endmodule
