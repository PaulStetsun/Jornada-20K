// SH7709S MMU placed between the integer pipeline LBus and the cache LBus.
// It translates virtual accesses before the cache sees them, handles the P4
// MMU control registers locally, and holds MMU fault metadata until the precise
// exception reaches WB and the exception handler acknowledges it.
module sh7709s_mmu_lbus (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        user_mode,
    input  wire        ldtlb,
    input  wire        i_i_squash,

    LBus.slave         V_BUS,
    LBus.master        P_BUS,

    output reg         mmu_fault_pending,
    output reg  [11:0] mmu_fault_expevt,
    output reg  [31:0] mmu_fault_vector,
    output reg  [31:0] mmu_fault_addr,
    output reg         mmu_fault_write,
    output reg         mmu_fault_fetch,
    output reg  [2:0]  mmu_fault_class,
    input  wire        mmu_fault_ack
);
    localparam [31:0] REG_MMUCR = 32'hFFFF_FFE0;
    localparam [31:0] REG_PTEH  = 32'hFFFF_FFF0;
    localparam [31:0] REG_PTEL  = 32'hFFFF_FFF4;
    localparam [31:0] REG_TTB   = 32'hFFFF_FFF8;

    // Address-only decode: req_ready must not depend on req_valid, or the
    // upstream pipeline's ready/valid prediction can form a combinational loop.
    wire mmu_reg_hit = !user_mode &&
        ((V_BUS.req_addr == REG_MMUCR) ||
         (V_BUS.req_addr == REG_PTEH)  ||
         (V_BUS.req_addr == REG_PTEL)  ||
         (V_BUS.req_addr == REG_TTB));

    wire mmu_reg_read = V_BUS.req_valid && mmu_reg_hit && !V_BUS.req_write;
    wire mmu_reg_write = mmu_reg_hit && V_BUS.req_write;

    wire [31:0] mmu_reg_rdata;
    wire [31:0] mmu_phys_addr;
    wire mmu_cacheable;
    wire mmu_translated;
    wire mmu_fault;
    wire [2:0] mmu_fault_kind;
    wire [11:0] mmu_fault_event;
    wire [31:0] mmu_fault_offset;
    wire [1:0] mmu_fault_way;

    reg local_rsp_valid;
    reg local_rsp_fetch;
    reg local_rsp_ifault;
    reg local_rsp_dfault;
    reg [31:0] local_rsp_rdata;

    wire can_accept_local = P_BUS.req_ready && !P_BUS.rsp_valid &&
                            !local_rsp_valid &&
                            (!mmu_fault_pending || mmu_fault_ack);
    wire can_accept_fault = !local_rsp_valid &&
                            (!mmu_fault_pending || mmu_fault_ack);

    // The core's LBus is a single shared request stream. MMU faults are
    // locally accepted and returned as a registered fault response.
    always @* begin
        if (local_rsp_valid || (mmu_fault_pending && !mmu_fault_ack))
            V_BUS.req_ready = 1'b0;
        else if (mmu_reg_hit)
            V_BUS.req_ready = can_accept_local;
        else if (mmu_fault)
            V_BUS.req_ready = can_accept_fault;
        else
            V_BUS.req_ready = P_BUS.req_ready;
    end

    wire accepted = V_BUS.req_valid && V_BUS.req_ready;
    wire accepted_fault = accepted && !mmu_reg_hit && mmu_fault;

    sh7709s_mmu u_mmu (
        .clk(clk),
        .reset_n(reset_n),

        .reg_write(accepted && mmu_reg_write),
        .reg_read(mmu_reg_read),
        .reg_addr(V_BUS.req_addr),
        .reg_wdata(V_BUS.req_wdata),
        .reg_rdata(mmu_reg_rdata),

        .ldtlb(ldtlb),

        .access_valid(!mmu_reg_hit),
        .access_commit(accepted_fault),
        .access_vaddr(V_BUS.req_addr),
        .access_write(V_BUS.req_write),
        .user_mode(user_mode),

        .physical_addr(mmu_phys_addr),
        .cacheable(mmu_cacheable),
        .translated(mmu_translated),

        .fault_valid(mmu_fault),
        .fault_class(mmu_fault_kind),
        .fault_expevt(mmu_fault_event),
        .fault_vector(mmu_fault_offset),
        .fault_way(mmu_fault_way)
    );

    // For a translated page, the PTE C bit selects the cacheable P0/P3
    // segment or the non-cacheable P2 alias. P1/P2 direct mappings keep their
    // architectural segment, and P4 keeps its full peripheral-register address.
    wire [2:0] virtual_segment = V_BUS.req_addr[31:29];
    wire [31:0] translated_bus_addr =
        (virtual_segment == 3'b111) ? mmu_phys_addr :
        (!mmu_cacheable)             ? {3'b101, mmu_phys_addr[28:0]} :
                                       {virtual_segment, mmu_phys_addr[28:0]};

    // MMU register accesses and faults never reach the cache. Ordinary
    // requests pass transparently to the cache with translated address bits.
    assign P_BUS.req_valid = V_BUS.req_valid &&
                             !mmu_reg_hit && !mmu_fault &&
                             !local_rsp_valid &&
                             (!mmu_fault_pending || mmu_fault_ack);
    assign P_BUS.req_write = V_BUS.req_write;
    assign P_BUS.req_size  = V_BUS.req_size;
    assign P_BUS.req_addr  = translated_bus_addr;
    assign P_BUS.req_addr_idx = translated_bus_addr[11:2];
    assign P_BUS.req_fetch = V_BUS.req_fetch;
    assign P_BUS.req_lock  = V_BUS.req_lock;
    assign P_BUS.req_wdata = V_BUS.req_wdata;
    assign P_BUS.req_wstrb = V_BUS.req_wstrb;

    // A local response has priority over a simultaneous cache response. Local
    // accesses are accepted only when the cache reports idle/no response, so
    // the two response sources should not overlap in normal operation.
    assign V_BUS.rsp_valid = local_rsp_valid ? 1'b1 : P_BUS.rsp_valid;
    assign V_BUS.rsp_fetch = local_rsp_valid ? local_rsp_fetch : P_BUS.rsp_fetch;
    assign V_BUS.rsp_dfault = local_rsp_valid ? local_rsp_dfault : P_BUS.rsp_dfault;
    assign V_BUS.rsp_ifault = local_rsp_valid ? local_rsp_ifault : P_BUS.rsp_ifault;
    assign V_BUS.rsp_rdata = local_rsp_valid ? local_rsp_rdata : P_BUS.rsp_rdata;
    assign V_BUS.rsp_inst = local_rsp_valid ? 16'd0 : P_BUS.rsp_inst;
    assign V_BUS.rsp_inst_sib = local_rsp_valid ? 16'd0 : P_BUS.rsp_inst_sib;
    assign V_BUS.rsp_pair = local_rsp_valid ? 1'b0 : P_BUS.rsp_pair;
    assign V_BUS.rsp_rdata_hit = local_rsp_valid ? local_rsp_rdata : P_BUS.rsp_rdata_hit;
    assign V_BUS.rsp_rdata_miss = local_rsp_valid ? local_rsp_rdata : P_BUS.rsp_rdata_miss;
    assign V_BUS.rsp_hit_d = local_rsp_valid ? 1'b0 : P_BUS.rsp_hit_d;

    assign P_BUS.rsp_ready = V_BUS.rsp_ready && !local_rsp_valid;

    always @(posedge clk) begin
        if (!reset_n) begin
            local_rsp_valid <= 1'b0;
            local_rsp_fetch <= 1'b0;
            local_rsp_ifault <= 1'b0;
            local_rsp_dfault <= 1'b0;
            local_rsp_rdata <= 32'd0;

            mmu_fault_pending <= 1'b0;
            mmu_fault_expevt <= 12'd0;
            mmu_fault_vector <= 32'd0;
            mmu_fault_addr <= 32'd0;
            mmu_fault_write <= 1'b0;
            mmu_fault_fetch <= 1'b0;
            mmu_fault_class <= 3'd0;
        end else begin
            if (local_rsp_valid && V_BUS.rsp_ready)
                local_rsp_valid <= 1'b0;

            if (accepted && mmu_reg_hit && !V_BUS.req_write) begin
                local_rsp_valid <= 1'b1;
                local_rsp_fetch <= 1'b0;
                local_rsp_ifault <= 1'b0;
                local_rsp_dfault <= 1'b0;
                local_rsp_rdata <= mmu_reg_rdata;
            end

            if (accepted_fault) begin
                local_rsp_valid <= 1'b1;
                local_rsp_fetch <= V_BUS.req_fetch;
                local_rsp_ifault <= V_BUS.req_fetch;
                local_rsp_dfault <= !V_BUS.req_fetch;
                local_rsp_rdata <= 32'd0;

                mmu_fault_pending <= 1'b1;
                mmu_fault_expevt <= mmu_fault_event;
                mmu_fault_vector <= mmu_fault_offset;
                mmu_fault_addr <= V_BUS.req_addr;
                mmu_fault_write <= V_BUS.req_write;
                mmu_fault_fetch <= V_BUS.req_fetch;
                mmu_fault_class <= mmu_fault_kind;
            end

            // Wrong-path instruction fetches can be squashed by a branch or
            // exception redirect. Do not leave their speculative TLB fault armed.
            if (mmu_fault_pending && mmu_fault_fetch && i_i_squash) begin
                mmu_fault_pending <= 1'b0;
                if (local_rsp_fetch)
                    local_rsp_valid <= 1'b0;
            end

            if (mmu_fault_ack)
                mmu_fault_pending <= 1'b0;
        end
    end
endmodule
