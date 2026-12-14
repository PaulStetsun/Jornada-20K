// SH7709/SH7709S MMU and 4-way, 32-set TLB.
// Register/entry layout follows the SH7709S hardware manual and NetBSD's
// public SH-3 register definitions. This module is intentionally standalone:
// the next integration step is to place the lookup in front of the HS3 cache
// and route MMU exceptions into cpu_core/exc_handler.
//
// MMUCR: SV[8], RC[5:4], TF[2] (write-only), IX[1], AT[0].
// PTEL:  PPN[28:10], V[8], PR[6:5], SZ[4], C[3], D[2], SH[1].
// SZ=0: 1 KiB page. SZ=1: 4 KiB page.

module sh7709s_mmu (
    input  wire        clk,
    input  wire        reset_n,

    // P4 memory-mapped MMU register port.
    input  wire        reg_write,
    input  wire        reg_read,
    input  wire [31:0] reg_addr,
    input  wire [31:0] reg_wdata,
    output reg  [31:0] reg_rdata,

    // Pulse when the CPU retires LDTLB.
    input  wire        ldtlb,

    // One-cycle CPU memory request. The CPU must suppress the request and
    // take the exception when fault_valid is asserted.
    input  wire        access_valid,
    input  wire [31:0] access_vaddr,
    input  wire        access_write,
    input  wire        user_mode,

    output reg  [31:0] physical_addr,
    output reg         cacheable,
    output reg         translated,

    // SH-3 exception event and vector offset.
    output reg         fault_valid,
    output reg  [2:0]  fault_class,
    output reg  [11:0] fault_expevt,
    output reg  [31:0] fault_vector,
    output reg  [1:0]  fault_way
);

    localparam [31:0] REG_MMUCR = 32'hFFFF_FFE0;
    localparam [31:0] REG_PTEH  = 32'hFFFF_FFF0;
    localparam [31:0] REG_PTEL  = 32'hFFFF_FFF4;
    localparam [31:0] REG_TTB   = 32'hFFFF_FFF8;
    localparam [31:0] REG_TEA   = 32'hFFFF_FFFC;

    localparam [2:0] FAULT_NONE     = 3'd0;
    localparam [2:0] FAULT_MISS     = 3'd1;
    localparam [2:0] FAULT_INVALID  = 3'd2;
    localparam [2:0] FAULT_PROTECT  = 3'd3;
    localparam [2:0] FAULT_PAGEWR   = 3'd4;
    localparam [2:0] FAULT_ADDRESS = 3'd5;

    reg [31:0] pteh;
    reg [31:0] ptel;
    reg [31:0] ttb;
    reg [31:0] tea;
    reg [31:0] mmucr;

    // 128 entries = 32 sets * 4 ways. "present" distinguishes reset
    // contents from an explicitly loaded V=0 entry (TLB invalid exception).
    reg        tlb_present [0:127];
    reg [14:0] tlb_vpn_hi  [0:127];  // VPN[31:17]
    reg [1:0]  tlb_vpn_lo  [0:127];  // VPN[11:10], used by 1 KiB pages
    reg [7:0]  tlb_asid    [0:127];
    reg        tlb_v       [0:127];
    reg [18:0] tlb_ppn     [0:127];  // PPN[28:10]
    reg [1:0]  tlb_pr      [0:127];
    reg        tlb_sz      [0:127];  // 0=1 KiB, 1=4 KiB
    reg        tlb_c       [0:127];
    reg        tlb_d       [0:127];
    reg        tlb_sh      [0:127];

    integer i;
    integer way_i;
    integer slot_i;
    integer lookup_index;
    integer first_invalid_way;
    integer selected_way;
    reg     tag_match;
    reg     hit;
    reg     hit_v;
    reg [18:0] hit_ppn;
    reg [1:0]  hit_pr;
    reg        hit_sz;
    reg        hit_c;
    reg        hit_d;

    // P4 MMU control registers are always visible to privileged software.
    always @* begin
        reg_rdata = 32'h0000_0000;
        if (reg_read) begin
            case (reg_addr)
                REG_MMUCR: reg_rdata = {23'd0, mmucr[8], 2'b00,
                                       mmucr[5:4], 1'b0, 1'b0,
                                       mmucr[1:0]};
                REG_PTEH:  reg_rdata = pteh;
                REG_PTEL:  reg_rdata = ptel;
                REG_TTB:   reg_rdata = ttb;
                REG_TEA:   reg_rdata = tea;
                default:   reg_rdata = 32'h0000_0000;
            endcase
        end
    end

    // Address translation and permission check.
    always @* begin
        physical_addr = {3'b000, access_vaddr[28:0]};
        cacheable = 1'b1;
        translated = 1'b0;
        fault_valid = 1'b0;
        fault_class = FAULT_NONE;
        fault_expevt = 12'h000;
        fault_vector = 32'h0000_0100;
        fault_way = 2'b00;

        lookup_index = access_vaddr[16:12];
        if (mmucr[1])
            lookup_index = lookup_index ^ pteh[4:0];

        first_invalid_way = -1;
        selected_way = -1;
        hit = 1'b0;
        hit_v = 1'b0;
        hit_ppn = 19'd0;
        hit_pr = 2'b00;
        hit_sz = 1'b0;
        hit_c = 1'b0;
        hit_d = 1'b0;

        // P4 (E/F segment) contains the SH-3's internal register space.
        if (access_vaddr[31:29] == 3'b111) begin
            physical_addr = access_vaddr;
            cacheable = 1'b0;
        end
        // A user-mode address with bit 31 set is an address error, regardless
        // of whether address translation is enabled.
        else if (access_valid && user_mode && access_vaddr[31]) begin
            fault_valid = 1'b1;
            fault_class = FAULT_ADDRESS;
            fault_expevt = access_write ? 12'h100 : 12'h0E0;
            fault_vector = 32'h0000_0100;
        end
        // MMU disabled: physical memory is the low 29-bit shadow.
        else if (!mmucr[0]) begin
            physical_addr = {3'b000, access_vaddr[28:0]};
            if (access_vaddr[31:29] == 3'b101)
                cacheable = 1'b0; // P2 is uncacheable.
            else
                cacheable = 1'b1;
        end
        // P1 is a fixed, cacheable mapping of the low 512 MiB.
        else if (!user_mode && access_vaddr[31:29] == 3'b100) begin
            physical_addr = {3'b000, access_vaddr[28:0]};
            cacheable = 1'b1;
        end
        // P2 is a fixed, non-cacheable mapping of the low 512 MiB.
        else if (!user_mode && access_vaddr[31:29] == 3'b101) begin
            physical_addr = {3'b000, access_vaddr[28:0]};
            cacheable = 1'b0;
        end
        // P0/U0 and P3 are translated through the TLB.
        else if (access_valid) begin
            for (way_i = 0; way_i < 4; way_i = way_i + 1) begin
                slot_i = lookup_index * 4 + way_i;

                if (!tlb_v[slot_i] && first_invalid_way < 0)
                    first_invalid_way = way_i;

                tag_match = tlb_present[slot_i] &&
                    (tlb_vpn_hi[slot_i] == access_vaddr[31:17]) &&
                    (tlb_sz[slot_i] ||
                     (tlb_vpn_lo[slot_i] == access_vaddr[11:10])) &&
                    (tlb_sh[slot_i] ||
                     ((!user_mode && mmucr[8])) ||
                     (tlb_asid[slot_i] == pteh[7:0]));

                if (tag_match && !hit) begin
                    hit = 1'b1;
                    selected_way = way_i;
                    hit_v = tlb_v[slot_i];
                    hit_ppn = tlb_ppn[slot_i];
                    hit_pr = tlb_pr[slot_i];
                    hit_sz = tlb_sz[slot_i];
                    hit_c = tlb_c[slot_i];
                    hit_d = tlb_d[slot_i];
                end
            end

            if (!hit) begin
                fault_valid = 1'b1;
                fault_class = FAULT_MISS;
                fault_expevt = access_write ? 12'h060 : 12'h040;
                fault_vector = 32'h0000_0400;
                if (first_invalid_way >= 0)
                    fault_way = first_invalid_way[1:0];
                else
                    fault_way = mmucr[5:4] + 2'd1;
            end else begin
                fault_way = selected_way[1:0];
                if (!hit_v) begin
                    fault_valid = 1'b1;
                    fault_class = FAULT_INVALID;
                    fault_expevt = access_write ? 12'h060 : 12'h040;
                end else if (access_write && !hit_d) begin
                    fault_valid = 1'b1;
                    fault_class = FAULT_PAGEWR;
                    fault_expevt = 12'h080;
                end else if ((user_mode && !hit_pr[1]) ||
                             (access_write && !hit_pr[0])) begin
                    fault_valid = 1'b1;
                    fault_class = FAULT_PROTECT;
                    fault_expevt = access_write ? 12'h0C0 : 12'h0A0;
                end else begin
                    translated = 1'b1;
                    cacheable = hit_c;
                    if (hit_sz)
                        physical_addr = {3'b000, hit_ppn[18:2],
                                         access_vaddr[11:0]};
                    else
                        physical_addr = {3'b000, hit_ppn,
                                         access_vaddr[9:0]};
                end
            end
        end
    end

    // Register file, exception side effects, TLB flush, and LDTLB.
    always @(posedge clk) begin
        if (!reset_n) begin
            pteh <= 32'h0000_0000;
            ptel <= 32'h0000_0000;
            ttb <= 32'h0000_0000;
            tea <= 32'h0000_0000;
            mmucr <= 32'h0000_0000;
            for (i = 0; i < 128; i = i + 1) begin
                tlb_present[i] <= 1'b0;
                tlb_vpn_hi[i] <= 15'd0;
                tlb_vpn_lo[i] <= 2'd0;
                tlb_asid[i] <= 8'd0;
                tlb_v[i] <= 1'b0;
                tlb_ppn[i] <= 19'd0;
                tlb_pr[i] <= 2'd0;
                tlb_sz[i] <= 1'b0;
                tlb_c[i] <= 1'b0;
                tlb_d[i] <= 1'b0;
                tlb_sh[i] <= 1'b0;
            end
        end else begin
            if (reg_write) begin
                case (reg_addr)
                    REG_MMUCR: begin
                        mmucr[8] <= reg_wdata[8];
                        mmucr[5:4] <= reg_wdata[5:4];
                        mmucr[1:0] <= reg_wdata[1:0];
                        // TF is write-one-to-flush and always reads as zero.
                        if (reg_wdata[2]) begin
                            for (i = 0; i < 128; i = i + 1)
                                tlb_v[i] <= 1'b0;
                        end
                    end
                    REG_PTEH: pteh <= {reg_wdata[31:10], 2'b00,
                                       reg_wdata[7:0]};
                    REG_PTEL: ptel <= reg_wdata;
                    REG_TTB:  ttb <= reg_wdata;
                    REG_TEA:  tea <= reg_wdata;
                    default: ;
                endcase
            end

            // A TLB exception records TEA/PTEH and selects the way that the
            // software exception handler will refill with the next LDTLB.
            if (access_valid && fault_valid) begin
                tea <= access_vaddr;
                if (fault_class != FAULT_ADDRESS) begin
                    pteh <= {access_vaddr[31:10], 2'b00, pteh[7:0]};
                    mmucr[5:4] <= fault_way;
                end
            end

            if (ldtlb) begin
                lookup_index = pteh[16:12];
                if (mmucr[1])
                    lookup_index = lookup_index ^ pteh[4:0];
                selected_way = mmucr[5:4];
                slot_i = lookup_index * 4 + selected_way;

                tlb_present[slot_i] <= 1'b1;
                tlb_vpn_hi[slot_i] <= pteh[31:17];
                tlb_vpn_lo[slot_i] <= pteh[11:10];
                tlb_asid[slot_i] <= pteh[7:0];
                tlb_v[slot_i] <= ptel[8];
                tlb_ppn[slot_i] <= ptel[28:10];
                tlb_pr[slot_i] <= ptel[6:5];
                tlb_sz[slot_i] <= ptel[4];
                tlb_c[slot_i] <= ptel[3];
                tlb_d[slot_i] <= ptel[2];
                tlb_sh[slot_i] <= ptel[1];
            end
        end
    end

endmodule
