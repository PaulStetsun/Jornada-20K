`default_nettype wire

// SH7709/SH7709S MMU and 4-way, 32-set (128-entry) BSRAM-backed TLB
// with full memory-mapped TLB Address Array (0xF2000000) & Data Array (0xF3000000) support.
//
// Optimized for Tang Nano 20K (GW2AR-18C):
//   - 4 ways x (32x25-bit AA + 32x25-bit DA) = 8 BSRAMs total (1 BSRAM per array).
//   - Valid (v) and Present (p) bits live in 256 FFs so MMUCR.TF flushes
//     all 128 entries in a single clock cycle.
//   - P1/P2/P4 and MMU-disabled accesses bypass the TLB with 0-cycle latency.
//   - Translated P0/U0/P3 accesses and memory-mapped TLB array reads take 1 cycle
//     for the synchronous BSRAM read (coordinated by sh7709s_mmu_lbus).
//
// MMUCR: SV[8], RC[5:4], TF[2] (write-only), IX[1], AT[0].
// PTEL:  PPN[28:10], V[8], PR[6:5], SZ[4], C[3], D[2], SH[1].
module sh7709s_mmu (
    input  wire        clk,
    input  wire        reset_n,

    // P4 memory-mapped MMU register & TLB array port
    input  wire        reg_write,
    input  wire        reg_read,
    input  wire [31:0] reg_addr,
    input  wire [31:0] reg_wdata,
    output reg  [31:0] reg_rdata,

    // Pulse when CPU retires LDTLB
    input  wire        ldtlb,

    // TLB lookup control (sync read on lookup_en; results valid next cycle)
    input  wire        lookup_en,
    input  wire        access_valid,
    input  wire        access_commit,
    input  wire [31:0] access_vaddr,
    input  wire        access_write,
    input  wire        access_fetch,
    input  wire        user_mode,

    // Combinational fast-path indicator: 1 if this address needs TLB lookup
    output wire        needs_tlb,

    output reg  [31:0] physical_addr,
    output reg         cacheable,
    output reg         translated,

    output reg         fault_valid,
    output reg  [2:0]  fault_class,
    output reg  [11:0] fault_expevt,
    output reg  [31:0] fault_vector,
    output reg  [1:0]  fault_way,
    output wire [31:0] dbg_ttb,
    output wire [7:0]  dbg_ttb_flags
);

    localparam [31:0] REG_MMUCR = 32'hFFFF_FFE0;
    localparam [31:0] REG_PTEH  = 32'hFFFF_FFF0;
    localparam [31:0] REG_PTEL  = 32'hFFFF_FFF4;
    localparam [31:0] REG_TTB   = 32'hFFFF_FFF8;
    localparam [31:0] REG_TEA   = 32'hFFFF_FFFC;

    localparam [2:0] FAULT_NONE    = 3'd0;
    localparam [2:0] FAULT_MISS    = 3'd1;
    localparam [2:0] FAULT_INVALID = 3'd2;
    localparam [2:0] FAULT_PROTECT = 3'd3;
    localparam [2:0] FAULT_PAGEWR  = 3'd4;
    localparam [2:0] FAULT_ADDRESS = 3'd5;

    reg [31:0] pteh;
    reg [31:0] ptel;
    reg [31:0] ttb;
    reg        ttb_seen_nz, ttb_zeroed, ttb_wr_zero;
    reg [3:0]  ttb_wr_cnt;
    assign dbg_ttb = ttb;
    assign dbg_ttb_flags = {ttb_seen_nz, ttb_zeroed, ttb_wr_zero, 1'b0, ttb_wr_cnt};
    reg [31:0] tea;
    reg [31:0] mmucr;

    // Split AA (25-bit) and DA (25-bit) BSRAMs per way so SH3_MMUAA (0xF2) and
    // SH3_MMUDA (0xF3) can be written independently without clobbering each other.
    // AA: [24:10] vpn_hi (15), [9:8] vpn_lo (2), [7:0] asid (8)
    // DA: [24:6]  ppn (19),    [5:4] pr (2), [3] sz, [2] c, [1] d, [0] sh
    (* syn_ramstyle = "block_ram" *) reg [24:0] aa0_ram [0:31];
    (* syn_ramstyle = "block_ram" *) reg [24:0] aa1_ram [0:31];
    (* syn_ramstyle = "block_ram" *) reg [24:0] aa2_ram [0:31];
    (* syn_ramstyle = "block_ram" *) reg [24:0] aa3_ram [0:31];

    (* syn_ramstyle = "block_ram" *) reg [24:0] da0_ram [0:31];
    (* syn_ramstyle = "block_ram" *) reg [24:0] da1_ram [0:31];
    (* syn_ramstyle = "block_ram" *) reg [24:0] da2_ram [0:31];
    (* syn_ramstyle = "block_ram" *) reg [24:0] da3_ram [0:31];

    reg [24:0] aa0_q, aa1_q, aa2_q, aa3_q;
    reg [24:0] da0_q, da1_q, da2_q, da3_q;

    // Valid & present bitmasks in FFs for 1-cycle reset and 1-cycle MMUCR.TF flush
    reg [31:0] way0_v, way1_v, way2_v, way3_v;
    reg [31:0] way0_p, way1_p, way2_p, way3_p;

    reg [4:0]  latched_idx;

    wire is_mmuaa = (reg_addr[31:24] == 8'hF2);
    wire is_mmuda = (reg_addr[31:24] == 8'hF3);
    wire is_mmarr = is_mmuaa || is_mmuda;
    wire [4:0] mm_idx = reg_addr[16:12];
    wire [1:0] mm_way = reg_addr[9:8];

    wire [4:0] req_idx = mmucr[1] ? (access_vaddr[16:12] ^ pteh[4:0]) : access_vaddr[16:12];
    wire [4:0] rd_idx  = is_mmarr ? mm_idx : req_idx;
    wire [4:0] wr_idx  = mmucr[1] ? (pteh[16:12] ^ pteh[4:0])         : pteh[16:12];
    wire [1:0] wr_way  = mmucr[5:4];

    wire [24:0] ldtlb_aa = {pteh[31:17], pteh[11:10], pteh[7:0]};
    wire [24:0] ldtlb_da = {ptel[28:10], ptel[6:5], ptel[4], ptel[3], ptel[2], ptel[1]};

    wire [24:0] mm_wr_aa = {reg_wdata[31:17], reg_wdata[11:10], reg_wdata[7:0]};
    wire [24:0] mm_wr_da = {reg_wdata[28:10], reg_wdata[6:5], reg_wdata[4], reg_wdata[3], reg_wdata[2], reg_wdata[1]};

    // Fast-path check: only P0/U0 and P3 with MMU enabled and valid privilege need TLB
    wire is_user_addr_err = user_mode && access_vaddr[31];
    wire is_odd_ifetch    = access_fetch && access_vaddr[0];
    wire is_p4            = (access_vaddr[31:29] == 3'b111);
    wire is_p1            = !user_mode && (access_vaddr[31:29] == 3'b100);
    wire is_p2            = !user_mode && (access_vaddr[31:29] == 3'b101);
    assign needs_tlb      = access_valid && mmucr[0] && !is_user_addr_err && !is_odd_ifetch && !is_p4 && !is_p1 && !is_p2;

    // Select way for memory-mapped TLB array read (uses latched synchronous BSRAM outputs)
    wire [24:0] mm_rd_aa = (mm_way == 2'd0) ? aa0_q : (mm_way == 2'd1) ? aa1_q : (mm_way == 2'd2) ? aa2_q : aa3_q;
    wire [24:0] mm_rd_da = (mm_way == 2'd0) ? da0_q : (mm_way == 2'd1) ? da1_q : (mm_way == 2'd2) ? da2_q : da3_q;
    wire        mm_rd_v  = (mm_way == 2'd0) ? way0_v[latched_idx] :
                           (mm_way == 2'd1) ? way1_v[latched_idx] :
                           (mm_way == 2'd2) ? way2_v[latched_idx] : way3_v[latched_idx];

    // P4 MMU control registers & memory-mapped TLB array read
    always @* begin
        reg_rdata = 32'h0000_0000;
        if (reg_read) begin
            if (is_mmuaa) begin
                reg_rdata = {mm_rd_aa[24:10], 5'd0, mm_rd_aa[9:8], 1'b0, mm_rd_v, mm_rd_aa[7:0]};
            end else if (is_mmuda) begin
                reg_rdata = {3'd0, mm_rd_da[24:6], 1'b0, mm_rd_v, 1'b0, mm_rd_da[5:0], 1'b0};
            end else begin
                case (reg_addr)
                    REG_MMUCR: reg_rdata = {23'd0, mmucr[8], 2'b00, mmucr[5:4], 2'b00, mmucr[1:0]};
                    REG_PTEH:  reg_rdata = pteh;
                    REG_PTEL:  reg_rdata = ptel;
                    REG_TTB:   reg_rdata = ttb;
                    REG_TEA:   reg_rdata = tea;
                    default:   reg_rdata = 32'h0000_0000;
                endcase
            end
        end
    end

    // Synchronous BSRAM read/write (LDTLB or memory-mapped MMUAA/MMUDA writes)
    always @(posedge clk) begin
        if (ldtlb) begin
            case (wr_way)
                2'd0: begin aa0_ram[wr_idx] <= ldtlb_aa; da0_ram[wr_idx] <= ldtlb_da; end
                2'd1: begin aa1_ram[wr_idx] <= ldtlb_aa; da1_ram[wr_idx] <= ldtlb_da; end
                2'd2: begin aa2_ram[wr_idx] <= ldtlb_aa; da2_ram[wr_idx] <= ldtlb_da; end
                2'd3: begin aa3_ram[wr_idx] <= ldtlb_aa; da3_ram[wr_idx] <= ldtlb_da; end
            endcase
        end else if (reg_write && is_mmuaa) begin
            case (mm_way)
                2'd0: aa0_ram[mm_idx] <= mm_wr_aa;
                2'd1: aa1_ram[mm_idx] <= mm_wr_aa;
                2'd2: aa2_ram[mm_idx] <= mm_wr_aa;
                2'd3: aa3_ram[mm_idx] <= mm_wr_aa;
            endcase
        end else if (reg_write && is_mmuda) begin
            case (mm_way)
                2'd0: da0_ram[mm_idx] <= mm_wr_da;
                2'd1: da1_ram[mm_idx] <= mm_wr_da;
                2'd2: da2_ram[mm_idx] <= mm_wr_da;
                2'd3: da3_ram[mm_idx] <= mm_wr_da;
            endcase
        end
        if (lookup_en) begin
            aa0_q       <= aa0_ram[rd_idx];
            aa1_q       <= aa1_ram[rd_idx];
            aa2_q       <= aa2_ram[rd_idx];
            aa3_q       <= aa3_ram[rd_idx];
            da0_q       <= da0_ram[rd_idx];
            da1_q       <= da1_ram[rd_idx];
            da2_q       <= da2_ram[rd_idx];
            da3_q       <= da3_ram[rd_idx];
            latched_idx <= rd_idx;
        end
    end

    // Compare all 4 ways using the synchronous RAM outputs + FF valid/present masks
    wire v0 = way0_v[latched_idx], v1 = way1_v[latched_idx], v2 = way2_v[latched_idx], v3 = way3_v[latched_idx];
    wire p0 = way0_p[latched_idx], p1 = way1_p[latched_idx], p2 = way2_p[latched_idx], p3 = way3_p[latched_idx];

    wire m0 = v0 && (aa0_q[24:10] == access_vaddr[31:17]) &&
              (da0_q[3] || (aa0_q[9:8] == access_vaddr[11:10])) &&
              (da0_q[0] || (!user_mode && mmucr[8]) || (aa0_q[7:0] == pteh[7:0]));
    wire m1 = v1 && (aa1_q[24:10] == access_vaddr[31:17]) &&
              (da1_q[3] || (aa1_q[9:8] == access_vaddr[11:10])) &&
              (da1_q[0] || (!user_mode && mmucr[8]) || (aa1_q[7:0] == pteh[7:0]));
    wire m2 = v2 && (aa2_q[24:10] == access_vaddr[31:17]) &&
              (da2_q[3] || (aa2_q[9:8] == access_vaddr[11:10])) &&
              (da2_q[0] || (!user_mode && mmucr[8]) || (aa2_q[7:0] == pteh[7:0]));
    wire m3 = v3 && (aa3_q[24:10] == access_vaddr[31:17]) &&
              (da3_q[3] || (aa3_q[9:8] == access_vaddr[11:10])) &&
              (da3_q[0] || (!user_mode && mmucr[8]) || (aa3_q[7:0] == pteh[7:0]));

    wire        hit     = m0 | m1 | m2 | m3;
    wire [1:0]  hit_way = m0 ? 2'd0 : m1 ? 2'd1 : m2 ? 2'd2 : 2'd3;
    wire        hit_v   = m0 ? v0   : m1 ? v1   : m2 ? v2   : v3;
    wire [24:0] hit_da  = m0 ? da0_q : m1 ? da1_q : m2 ? da2_q : da3_q;

    wire [18:0] hit_ppn = hit_da[24:6];
    wire [1:0]  hit_pr  = hit_da[5:4];
    wire        hit_sz  = hit_da[3];
    wire        hit_c   = hit_da[2];
    wire        hit_d   = hit_da[1];

    wire [1:0] miss_way = !v0 ? 2'd0 : !v1 ? 2'd1 : !v2 ? 2'd2 : !v3 ? 2'd3 : (mmucr[5:4] + 2'd1);

    always @* begin
        physical_addr = {3'b000, access_vaddr[28:0]};
        cacheable     = 1'b1;
        translated    = 1'b0;
        fault_valid   = 1'b0;
        fault_class   = FAULT_NONE;
        fault_expevt  = 12'h000;
        fault_vector  = 32'h0000_0100;
        fault_way     = 2'b00;

        if (access_valid && (is_user_addr_err || is_odd_ifetch)) begin
            fault_valid  = 1'b1;
            fault_class  = FAULT_ADDRESS;
            fault_expevt = (access_write && !is_odd_ifetch) ? 12'h100 : 12'h0E0;
            fault_vector = 32'h0000_0100;
        end else if (is_p4) begin
            physical_addr = access_vaddr;
            cacheable     = 1'b0;
        end else if (!mmucr[0]) begin
            physical_addr = {3'b000, access_vaddr[28:0]};
            cacheable     = (access_vaddr[31:29] != 3'b101);
        end else if (is_p1) begin
            physical_addr = {3'b000, access_vaddr[28:0]};
            cacheable     = 1'b1;
        end else if (is_p2) begin
            physical_addr = {3'b000, access_vaddr[28:0]};
            cacheable     = 1'b0;
        end else if (access_valid) begin
            if (!hit) begin
                fault_valid  = 1'b1;
                fault_class  = FAULT_MISS;
                fault_expevt = access_write ? 12'h060 : 12'h040;
                fault_vector = 32'h0000_0400;
                fault_way    = miss_way;
            end else begin
                fault_way = hit_way;
                if (!hit_v) begin
                    fault_valid  = 1'b1;
                    fault_class  = FAULT_INVALID;
                    fault_expevt = access_write ? 12'h060 : 12'h040;
                end else if (access_write && !hit_d) begin
                    fault_valid  = 1'b1;
                    fault_class  = FAULT_PAGEWR;
                    fault_expevt = 12'h080;
                end else if ((user_mode && !hit_pr[1]) || (access_write && !hit_pr[0])) begin
                    fault_valid  = 1'b1;
                    fault_class  = FAULT_PROTECT;
                    fault_expevt = access_write ? 12'h0C0 : 12'h0A0;
                end else begin
                    translated = 1'b1;
                    cacheable  = hit_c;
                    if (hit_sz)
                        physical_addr = {3'b000, hit_ppn[18:2], access_vaddr[11:0]};
                    else
                        physical_addr = {3'b000, hit_ppn, access_vaddr[9:0]};
                end
            end
        end
    end

    // Register file, exception side effects, 1-cycle TF flush, MMUAA/MMUDA & LDTLB metadata
    always @(posedge clk) begin
        if (!reset_n) begin
            pteh   <= 32'h0000_0000;
            ptel   <= 32'h0000_0000;
            ttb    <= 32'h0000_0000;
            ttb_seen_nz <= 1'b0; ttb_zeroed <= 1'b0; ttb_wr_zero <= 1'b0; ttb_wr_cnt <= 4'd0;
            tea    <= 32'h0000_0000;
            mmucr  <= 32'h0000_0000;
            way0_v <= 32'd0; way1_v <= 32'd0; way2_v <= 32'd0; way3_v <= 32'd0;
            way0_p <= 32'd0; way1_p <= 32'd0; way2_p <= 32'd0; way3_p <= 32'd0;
        end else begin
            if (reg_write) begin
                if (is_mmuaa) begin
                    case (mm_way)
                        2'd0: begin way0_v[mm_idx] <= reg_wdata[8]; way0_p[mm_idx] <= reg_wdata[8]; end
                        2'd1: begin way1_v[mm_idx] <= reg_wdata[8]; way1_p[mm_idx] <= reg_wdata[8]; end
                        2'd2: begin way2_v[mm_idx] <= reg_wdata[8]; way2_p[mm_idx] <= reg_wdata[8]; end
                        2'd3: begin way3_v[mm_idx] <= reg_wdata[8]; way3_p[mm_idx] <= reg_wdata[8]; end
                    endcase
                end else if (is_mmuda) begin
                    case (mm_way)
                        2'd0: begin way0_v[mm_idx] <= reg_wdata[8]; if (reg_wdata[8]) way0_p[mm_idx] <= 1'b1; end
                        2'd1: begin way1_v[mm_idx] <= reg_wdata[8]; if (reg_wdata[8]) way1_p[mm_idx] <= 1'b1; end
                        2'd2: begin way2_v[mm_idx] <= reg_wdata[8]; if (reg_wdata[8]) way2_p[mm_idx] <= 1'b1; end
                        2'd3: begin way3_v[mm_idx] <= reg_wdata[8]; if (reg_wdata[8]) way3_p[mm_idx] <= 1'b1; end
                    endcase
                end else begin
                    case (reg_addr)
                        REG_MMUCR: begin
                            mmucr[8]   <= reg_wdata[8];
                            mmucr[5:4] <= reg_wdata[5:4];
                            mmucr[1:0] <= reg_wdata[1:0];
                            if (reg_wdata[2]) begin
                                way0_v <= 32'd0; way1_v <= 32'd0; way2_v <= 32'd0; way3_v <= 32'd0;
                                way0_p <= 32'd0; way1_p <= 32'd0; way2_p <= 32'd0; way3_p <= 32'd0;
                            end
                        end
                        REG_PTEH: pteh <= {reg_wdata[31:10], 2'b00, reg_wdata[7:0]};
                        REG_PTEL: ptel <= reg_wdata;
                        REG_TTB:  begin ttb <= reg_wdata; if (reg_wdata != 0) ttb_seen_nz <= 1'b1; else if (ttb_seen_nz) ttb_wr_zero <= 1'b1; if (ttb_wr_cnt != 4'd15) ttb_wr_cnt <= ttb_wr_cnt + 4'd1; end
                        REG_TEA:  tea  <= reg_wdata;
                        default: ;
                    endcase
                end
            end

            if (ttb_seen_nz && ttb == 32'd0) ttb_zeroed <= 1'b1;
            if (access_commit && fault_valid) begin
                tea <= access_vaddr;
                if (fault_class != FAULT_ADDRESS) begin
                    pteh       <= {access_vaddr[31:10], 2'b00, pteh[7:0]};
                    mmucr[5:4] <= fault_way;
                end
            end

            if (ldtlb) begin
                case (wr_way)
                    2'd0: begin way0_p[wr_idx] <= 1'b1; way0_v[wr_idx] <= ptel[8]; end
                    2'd1: begin way1_p[wr_idx] <= 1'b1; way1_v[wr_idx] <= ptel[8]; end
                    2'd2: begin way2_p[wr_idx] <= 1'b1; way2_v[wr_idx] <= ptel[8]; end
                    2'd3: begin way3_p[wr_idx] <= 1'b1; way3_v[wr_idx] <= ptel[8]; end
                endcase
            end
        end
    end

endmodule

`default_nettype wire
