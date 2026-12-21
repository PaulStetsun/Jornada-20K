`default_nettype wire

// SH7709S MMU LBus bridge for BSRAM-backed TLB.
// - P1/P2/P4 and MMU-disabled accesses pass through with 0-cycle overhead.
// - Translated P0/U0/P3 accesses take 1 cycle to read the synchronous BSRAM TLB,
//   then forward to the cache or raise a precise TLB exception.
module sh7709s_mmu_lbus (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        user_mode,
    input  wire        ldtlb,
    input  wire        i_i_squash,
    input  wire        i_if_flush,

    LBus.slave         V_BUS,
    LBus.master        P_BUS,

    output reg         mmu_fault_pending,
    output reg  [11:0] mmu_fault_expevt,
    output reg  [31:0] mmu_fault_vector,
    output reg  [31:0] mmu_fault_addr,
    output reg         mmu_fault_write,
    output reg         mmu_fault_fetch,
    output reg  [2:0]  mmu_fault_class,
    input  wire        mmu_fault_ack,
    output wire [31:0] dbg_ttb,
    output wire [7:0]  dbg_ttb_flags
);
    localparam [31:0] REG_MMUCR = 32'hFFFF_FFE0;
    localparam [31:0] REG_PTEH  = 32'hFFFF_FFF0;
    localparam [31:0] REG_PTEL  = 32'hFFFF_FFF4;
    localparam [31:0] REG_TTB   = 32'hFFFF_FFF8;
    localparam [31:0] REG_TEA   = 32'hFFFF_FFFC;

    // int_pipe does not gate L_BUS.req_write with !req_fetch (cache gates it internally).
    // Always qualify writes and MMU register hits with !V_BUS.req_fetch so instruction
    // fetches never appear as writes to the MMU or mismatch exc_handler's mmu_fault_write!
    wire req_is_write = !V_BUS.req_fetch && V_BUS.req_write;
    wire mmu_arr_hit  = !user_mode && !V_BUS.req_fetch && (V_BUS.req_addr[31:25] == 7'b1111_001); // 0xF2/0xF3 MMUAA/MMUDA
    wire mmu_reg_hit  = !user_mode && !V_BUS.req_fetch &&
        ((V_BUS.req_addr == REG_MMUCR) ||
         (V_BUS.req_addr == REG_PTEH)  ||
         (V_BUS.req_addr == REG_PTEL)  ||
         (V_BUS.req_addr == REG_TTB)   ||
         (V_BUS.req_addr == REG_TEA)   ||
         mmu_arr_hit);

    wire mmu_reg_read  = V_BUS.req_valid && mmu_reg_hit && !req_is_write;
    wire mmu_reg_write = mmu_reg_hit && req_is_write;
    wire mmu_arr_read  = mmu_arr_hit && !req_is_write;

    wire [31:0] mmu_reg_rdata;
    wire [31:0] mmu_phys_addr;
    wire        mmu_cacheable;
    wire        mmu_translated;
    wire        mmu_needs_tlb;
    wire        mmu_fault;
    wire [2:0]  mmu_fault_kind;
    wire [11:0] mmu_fault_event;
    wire [31:0] mmu_fault_offset;
    wire [1:0]  mmu_fault_way;

    reg        tlb_ready;  // 1 when synchronous BSRAM read for current V_BUS.req_addr is ready
    reg [31:0] tlb_addr_q;

    reg        local_rsp_valid;
    reg        local_rsp_fetch;
    reg        local_rsp_ifault;
    reg        local_rsp_dfault;
    reg [31:0] local_rsp_rdata;

    wire fault_block         = (mmu_fault_pending && !mmu_fault_ack) && (!mmu_fault_fetch || V_BUS.req_fetch);
    wire blocked             = local_rsp_valid || fault_block;
    wire can_accept_local_wr = !blocked;
    wire can_accept_local_rd = !blocked && !(P_BUS.rsp_valid && !P_BUS.rsp_fetch);
    wire can_accept_fault    = !blocked;

    // Issue synchronous TLB BSRAM read when a translated request or MMUAA/MMUDA read arrives
    wire tlb_lookup_ready = tlb_ready && (tlb_addr_q[31:10] == V_BUS.req_addr[31:10]);
    wire tlb_needs_sync   = mmu_needs_tlb || mmu_arr_read;
    wire tlb_stall        = tlb_needs_sync && !tlb_lookup_ready;
    wire tlb_lookup_en    = V_BUS.req_valid && tlb_needs_sync && !tlb_lookup_ready && !blocked;

    always @* begin
        if (blocked)
            V_BUS.req_ready = 1'b0;
        else if (tlb_stall)
            V_BUS.req_ready = 1'b0;
        else if (mmu_reg_hit)
            V_BUS.req_ready = req_is_write ? can_accept_local_wr : can_accept_local_rd;
        else if (mmu_fault)
            V_BUS.req_ready = can_accept_fault;
        else
            V_BUS.req_ready = P_BUS.req_ready;
    end

    wire accepted       = V_BUS.req_valid && V_BUS.req_ready;
    wire accepted_fault = accepted && !mmu_reg_hit && mmu_fault;

    sh7709s_mmu u_mmu (
        .clk           (clk),
        .reset_n       (reset_n),
        .reg_write     (accepted && mmu_reg_write),
        .reg_read      (mmu_reg_read),
        .reg_addr      (V_BUS.req_addr),
        .reg_wdata     (V_BUS.req_wdata),
        .reg_rdata     (mmu_reg_rdata),
        .ldtlb         (ldtlb),
        .lookup_en     (tlb_lookup_en),
        .access_valid  (!mmu_reg_hit),
        .access_commit (accepted_fault),
        .access_vaddr  (V_BUS.req_addr),
        .access_write  (req_is_write),
        .access_fetch  (V_BUS.req_fetch),
        .user_mode     (user_mode),
        .needs_tlb     (mmu_needs_tlb),
        .physical_addr (mmu_phys_addr),
        .cacheable     (mmu_cacheable),
        .translated    (mmu_translated),
        .fault_valid   (mmu_fault),
        .fault_class   (mmu_fault_kind),
        .fault_expevt  (mmu_fault_event),
        .fault_vector  (mmu_fault_offset),
        .fault_way     (mmu_fault_way),
        .dbg_ttb       (dbg_ttb),
        .dbg_ttb_flags (dbg_ttb_flags)
    );

    wire [2:0]  virtual_segment = V_BUS.req_addr[31:29];
    wire [31:0] translated_bus_addr =
        (virtual_segment == 3'b111) ? mmu_phys_addr :
        (!mmu_cacheable)             ? {3'b101, mmu_phys_addr[28:0]} :
                                       {virtual_segment, mmu_phys_addr[28:0]};

    assign P_BUS.req_valid    = V_BUS.req_valid && !mmu_reg_hit && !tlb_stall && !mmu_fault && !blocked;
    assign P_BUS.req_write    = P_BUS.req_valid && V_BUS.req_write;
    assign P_BUS.req_size     = V_BUS.req_size;
    assign P_BUS.req_addr     = translated_bus_addr;
    assign P_BUS.req_addr_idx = translated_bus_addr[11:2];
    assign P_BUS.req_fetch    = V_BUS.req_fetch;
    assign P_BUS.req_lock     = V_BUS.req_lock;
    assign P_BUS.req_wdata    = V_BUS.req_wdata;
    assign P_BUS.req_wstrb    = V_BUS.req_wstrb;

    // DATA responses from P_BUS must have strict priority over local IF fault responses,
    // matching cache.sv's D-over-I response arbitration (prevents head-of-line deadlock
    // when int_pipe's MA stage waits for a P_BUS D-load before accepting the IF response).
    wire p_bus_d_rsp   = P_BUS.rsp_valid && !P_BUS.rsp_fetch;
    wire use_local_rsp = local_rsp_valid && !(local_rsp_fetch && p_bus_d_rsp);

    assign V_BUS.rsp_valid      = use_local_rsp ? 1'b1             : P_BUS.rsp_valid;
    assign V_BUS.rsp_fetch      = use_local_rsp ? local_rsp_fetch  : P_BUS.rsp_fetch;
    assign V_BUS.rsp_dfault     = use_local_rsp ? local_rsp_dfault : P_BUS.rsp_dfault;
    assign V_BUS.rsp_ifault     = use_local_rsp ? local_rsp_ifault : P_BUS.rsp_ifault;
    assign V_BUS.rsp_rdata      = use_local_rsp ? local_rsp_rdata  : P_BUS.rsp_rdata;
    assign V_BUS.rsp_inst       = use_local_rsp ? 16'd0            : P_BUS.rsp_inst;
    assign V_BUS.rsp_inst_sib   = use_local_rsp ? 16'd0            : P_BUS.rsp_inst_sib;
    assign V_BUS.rsp_pair       = use_local_rsp ? 1'b0             : P_BUS.rsp_pair;
    assign V_BUS.rsp_rdata_hit  = use_local_rsp ? local_rsp_rdata  : P_BUS.rsp_rdata_hit;
    assign V_BUS.rsp_rdata_miss = use_local_rsp ? local_rsp_rdata  : P_BUS.rsp_rdata_miss;
    assign V_BUS.rsp_hit_d      = use_local_rsp ? 1'b0             : P_BUS.rsp_hit_d;

    assign P_BUS.rsp_ready = V_BUS.rsp_ready && !use_local_rsp;

    always @(posedge clk) begin
        if (!reset_n) begin
            tlb_ready         <= 1'b0;
            tlb_addr_q        <= 32'd0;
            local_rsp_valid   <= 1'b0;
            local_rsp_fetch   <= 1'b0;
            local_rsp_ifault  <= 1'b0;
            local_rsp_dfault  <= 1'b0;
            local_rsp_rdata   <= 32'd0;
            mmu_fault_pending <= 1'b0;
            mmu_fault_expevt  <= 12'd0;
            mmu_fault_vector  <= 32'd0;
            mmu_fault_addr    <= 32'd0;
            mmu_fault_write   <= 1'b0;
            mmu_fault_fetch   <= 1'b0;
            mmu_fault_class   <= 3'd0;
        end else begin
            if (ldtlb || (accepted && mmu_reg_write)) begin
                tlb_ready <= 1'b0;
            end else if (tlb_lookup_en) begin
                tlb_ready  <= 1'b1;
                tlb_addr_q <= V_BUS.req_addr;
            end else if (accepted || (V_BUS.req_fetch && i_i_squash)) begin
                tlb_ready <= 1'b0;
            end

            if (use_local_rsp && V_BUS.rsp_ready)
                local_rsp_valid <= 1'b0;

            if (accepted && mmu_reg_hit && !req_is_write) begin
                local_rsp_valid  <= 1'b1;
                local_rsp_fetch  <= 1'b0;
                local_rsp_ifault <= 1'b0;
                local_rsp_dfault <= 1'b0;
                local_rsp_rdata  <= mmu_reg_rdata;
            end

            if (accepted_fault) begin
                local_rsp_valid   <= 1'b1;
                local_rsp_fetch   <= V_BUS.req_fetch;
                local_rsp_ifault  <= V_BUS.req_fetch;
                local_rsp_dfault  <= !V_BUS.req_fetch;
                local_rsp_rdata   <= 32'd0;

                mmu_fault_pending <= 1'b1;
                mmu_fault_expevt  <= mmu_fault_event;
                mmu_fault_vector  <= mmu_fault_offset;
                mmu_fault_addr    <= V_BUS.req_addr;
                mmu_fault_write   <= req_is_write;
                mmu_fault_fetch   <= V_BUS.req_fetch;
                mmu_fault_class   <= mmu_fault_kind;
            end

            if (mmu_fault_pending && mmu_fault_fetch &&
                ((local_rsp_valid && local_rsp_fetch && i_i_squash) || i_if_flush)) begin
                mmu_fault_pending <= 1'b0;
                if (local_rsp_valid && local_rsp_fetch && i_i_squash)
                    local_rsp_valid <= 1'b0;
            end

            if (mmu_fault_ack) begin
                mmu_fault_pending <= 1'b0;
                local_rsp_valid   <= 1'b0;
            end
        end
    end
endmodule

`default_nettype wire
