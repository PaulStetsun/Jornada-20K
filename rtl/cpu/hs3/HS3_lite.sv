`default_nettype wire

// Lean HS3 SH7709S top for Tang Nano 20K (GW2AR-18C).
// Preserves full SH-3 CPU core (pipeline + 16KB cache + BSRAM MMU + exceptions),
// CPG/WDT, INTC, TMU, RTC, and IOPORT (PFC 8x16 keyboard matrix), while
// replacing the 2,482-line external BSC + 4-ch DMAC with bsc_lite and a clean
// 32-bit external SoC bus.
module HS3_lite #(
    parameter [31:0] RESET_PC    = 32'hA000_0000,
    parameter        BIG_ENDIAN  = 1'b0,
    parameter        DISABLE_CEN = 1'b1,
    parameter        MMU_ENABLE  = 1'b1
) (
    input  wire        i_POR_n,
    input  wire        i_RST_n,
    input  wire        i_CLK,
    input  wire        i_CEN,
    input  wire        i_EXTAL2,

    // Clean external SoC memory/peripheral bus
    output wire        o_EXT_REQ,
    output wire        o_EXT_WR,
    output wire [1:0]  o_EXT_SIZE,
    output wire [28:0] o_EXT_ADDR,
    output wire [31:0] o_EXT_WDATA,
    output wire [3:0]  o_EXT_WSTRB,
    input  wire        i_EXT_ACK,
    input  wire [31:0] i_EXT_RDATA,

    // Interrupts
    input  wire        i_NMI,
    input  wire        i_ADC_IRQ,
    input  wire        i_SCIF_IRQ,

    // I/O Ports (Jornada 620LX keyboard matrix + IRQ/IRL pins)
    input  wire [7:0]  i_PTC_I,
    output wire [7:0]  o_PTD_O,
    output wire [7:0]  o_PTD_OE,
    input  wire [7:0]  i_PTE_I,
    output wire [7:0]  o_PTE_O,
    output wire [7:0]  o_PTE_OE,
    input  wire [7:0]  i_PTF_I,
    input  wire [7:0]  i_PTH_I,
    input  wire [7:0]  i_SCPT_I,

    // Live debug visibility (non-intrusive)
    output wire [31:0] o_DBG_PC,
    output wire [11:0] o_DBG_EXPEVT,
    output wire [31:0] o_DBG_TEA
);

    wire wdt_rst_por_n;
    wire wdt_rst_man_n;
    wire iti_req;
    wire peri_pcen;
    wire bus_pcen, bus_ncen;
    wire ckio_unused;

    wire rst_por_n = i_POR_n & wdt_rst_por_n;
    wire rst_man_n = i_RST_n & wdt_rst_man_n;
    wire rst_all_n = rst_por_n & rst_man_n;
    wire cen       = DISABLE_CEN ? 1'b1 : i_CEN;

    IBus_1 IBUS1_CORE();
    IBus_1 IBUS1_BRG();
    IBus_1 IBUS1_BSC();
    IBus_2 IBUS2_CPG();
    IBus_2 IBUS2_INTC_HI();
    IBus_2 IBUS2_INTC_LO();
    IBus_2 PBUS1_TMU();
    IBus_2 PBUS1_RTC();
    IBus_2 PBUS2_PORT();

    ibus_splitter u_split (
        .i_RST_n  (rst_all_n ),
        .i_CLK    (i_CLK     ),
        .i_CEN    (cen       ),
        .CORE_BUS (IBUS1_CORE),
        .BRG_BUS  (IBUS1_BRG ),
        .EXT_BUS  (IBUS1_BSC )
    );

    ibus_bridge u_bridge (
        .i_RST_n     (rst_all_n    ),
        .i_CLK       (i_CLK        ),
        .i_CEN       (cen          ),
        .I_BUS       (IBUS1_BRG    ),
        .REG_CPG     (IBUS2_CPG    ),
        .REG_INTC_HI (IBUS2_INTC_HI),
        .REG_INTC_LO (IBUS2_INTC_LO)
    );

    bsc_lite #(
        .BIG_ENDIAN (BIG_ENDIAN)
    ) u_bsc (
        .i_POR_n     (rst_por_n   ),
        .i_RST_n     (rst_all_n   ),
        .i_CLK       (i_CLK       ),
        .i_CEN       (cen         ),
        .I_BUS       (IBUS1_BSC   ),
        .REG_TMU     (PBUS1_TMU   ),
        .REG_RTC     (PBUS1_RTC   ),
        .REG_PORT    (PBUS2_PORT  ),
        .o_EXT_REQ   (o_EXT_REQ   ),
        .o_EXT_WR    (o_EXT_WR    ),
        .o_EXT_SIZE  (o_EXT_SIZE  ),
        .o_EXT_ADDR  (o_EXT_ADDR  ),
        .o_EXT_WDATA (o_EXT_WDATA ),
        .o_EXT_WSTRB (o_EXT_WSTRB ),
        .i_EXT_ACK   (i_EXT_ACK   ),
        .i_EXT_RDATA (i_EXT_RDATA )
    );

    wire        nmi_valid, nmi_blmsk, nmi_ack;
    wire        int_valid, int_ack;
    wire [3:0]  int_level;
    wire [11:0] int_code;
    wire [31:0] core_sr;

    wire        dbg_exc_valid;
    wire [3:0]  dbg_exc_cause;
    wire [31:0] dbg_exc_pc;
    wire [31:0] dbg_exc_addr;
    wire [31:0] dbg_fetch_pc;
    wire [11:0] dbg_expevt_w;
    wire [31:0] dbg_tea_w;
    wire [31:0] dbg_spc_w;
    wire [31:0] dbg_pr_w;
    wire        dbg_exc_entry_w;
    wire        dbg_ret_valid_w;
    wire [31:0] dbg_ret_pc_w;
    wire        dbg_ret_gpr_we_w;
    wire [4:0]  dbg_ret_gpr_w;
    wire [31:0] dbg_ret_gpr_data_w;

    reg         bl_fault_lat;
    reg [31:0]  bl_fault_pc;
    reg [3:0]   bl_fault_cause;
    reg [31:0]  bl_fault_addr;
    wire [31:0] dbg_stall_info_w;
    wire [7:0]  dbg_ttb_flags_w;
    reg  [7:0]  bl_ttb_flags;
    reg  [31:0] bl_ttb;
    always @(posedge i_CLK or negedge i_POR_n) begin
        if (!i_POR_n) begin
            bl_fault_lat   <= 1'b0;
            bl_fault_pc    <= 32'd0;
            bl_fault_cause <= 4'd0;
            bl_fault_addr  <= 32'd0;
            bl_ttb_flags   <= 8'd0;
            bl_ttb         <= 32'd0;
        end else begin
            if (dbg_exc_valid && core_sr[28] && !bl_fault_lat) begin
                bl_fault_lat   <= 1'b1;
                bl_fault_pc    <= dbg_exc_pc;
                bl_fault_cause <= dbg_exc_cause;
                bl_fault_addr  <= dbg_exc_addr;
                bl_ttb_flags   <= dbg_ttb_flags_w;
                bl_ttb         <= dbg_stall_info_w;
            end
        end
    end
    assign o_DBG_PC     = bl_fault_lat ? bl_fault_pc             : dbg_fetch_pc;
    assign o_DBG_EXPEVT = bl_fault_lat ? {bl_ttb_flags[7:6], bl_ttb_flags[5], bl_ttb_flags[4], bl_fault_cause[3:0], 4'h0} : dbg_expevt_w;
    assign o_DBG_TEA    = bl_fault_lat ? bl_ttb : dbg_tea_w;

    cpu_core #(
        .RESET_PC   (RESET_PC  ),
        .BIG_ENDIAN (BIG_ENDIAN),
        .MMU_ENABLE (MMU_ENABLE)
    ) u_core (
        .i_POR_n        (rst_por_n   ),
        .i_RST_n        (rst_man_n   ),
        .i_CLK          (i_CLK       ),
        .i_CEN          (cen         ),
        .I_BUS          (IBUS1_CORE  ),
        .o_MON_VLD      (),
        .o_MON_CGEN     (),
        .o_MON_CSDR     (),
        .o_MON_WR       (),
        .o_MON_BST      (),
        .i_MON_A2SDR    (1'b0        ),
        .i_MON_A3SDR    (1'b0        ),
        .i_NMI_VALID    (nmi_valid   ),
        .i_NMI_BLMSK    (nmi_blmsk   ),
        .i_INT_VALID    (int_valid   ),
        .i_INT_LEVEL    (int_level   ),
        .i_INT_CODE     (int_code    ),
        .o_INT_ACK      (int_ack     ),
        .o_NMI_ACK      (nmi_ack     ),
        .dbg_o_RETIRE_VALID     (dbg_ret_valid_w), .dbg_o_RETIRE_PC        (dbg_ret_pc_w), .dbg_o_RETIRE_INST  (),
        .dbg_o_RETIRE_GPR_WE    (dbg_ret_gpr_we_w), .dbg_o_RETIRE_GPR       (dbg_ret_gpr_w), .dbg_o_RETIRE_GPR_DATA(dbg_ret_gpr_data_w),
        .dbg_o_FETCH_PC         (dbg_fetch_pc), .dbg_o_SR          (core_sr), .dbg_o_GBR   (),
        .dbg_o_SSR              (), .dbg_o_SPC              (dbg_spc_w), .dbg_o_VBR          (),
        .dbg_o_MACH             (), .dbg_o_MACL             (), .dbg_o_PR           (dbg_pr_w),
        .dbg_o_TRA              (), .dbg_o_EXPEVT           (dbg_expevt_w), .dbg_o_INTEVT (),
        .dbg_o_TEA              (dbg_tea_w), .dbg_o_EXC_VALID (dbg_exc_valid), .dbg_o_EXC_CAUSE (dbg_exc_cause),
        .dbg_o_EXC_PC           (dbg_exc_pc), .dbg_o_EXC_IN_DELAY_SLOT(), .dbg_o_EXC_ACCESS_WRITE(),
        .dbg_o_EXC_ACCESS_ADDR  (dbg_exc_addr), .dbg_o_TRAPA_VALID      (), .dbg_o_TRAPA_IMM    (),
        .dbg_o_RTE_VALID        (),
        .o_EXCEPTION_ENTRY_VALID(dbg_exc_entry_w), .o_EXCEPTION_ENTRY_PC   (),
        .o_SLEEP_VALID          (), .o_LDTLB_VALID          (),
        .dbg_o_STALL_INFO       (dbg_stall_info_w),
        .dbg_o_TTB_FLAGS        (dbg_ttb_flags_w)
    );

    cpg_wdt u_cpg_wdt (
        .i_POR_n        (i_POR_n       ),
        .i_RST_n        (i_RST_n       ),
        .i_CLK          (i_CLK         ),
        .i_CEN          (cen           ),
        .REG_BUS        (IBUS2_CPG     ),
        .o_PERI_PCEN    (peri_pcen     ),
        .o_BUS_PCEN     (bus_pcen      ),
        .o_BUS_NCEN     (bus_ncen      ),
        .o_CKIO         (ckio_unused   ),
        .o_WDT_RST_POR_n(wdt_rst_por_n ),
        .o_WDT_RST_MAN_n(wdt_rst_man_n ),
        .o_ITI_REQ      (iti_req       )
    );

    wire [3:0] tmu_req;
    wire       tclk_o, tclk_oe;
    wire       rtcclk, rtc_tick;
    wire [2:0] rtc_req;

    tmu u_tmu (
        .i_RST_n     (rst_all_n  ),
        .i_CLK       (i_CLK      ),
        .i_CEN       (cen        ),
        .i_PERI_PCEN (peri_pcen  ),
        .REG_BUS     (PBUS1_TMU  ),
        .i_TCLK      (i_PTH_I[7] ),
        .o_TCLK_O    (tclk_o     ),
        .o_TCLK_OE   (tclk_oe    ),
        .i_RTC_TICK  (rtc_tick   ),
        .i_RTCCLK    (rtcclk     ),
        .o_TMU_REQ   (tmu_req    )
    );

    rtc u_rtc (
        .i_POR_n    (rst_por_n ),
        .i_RST_n    (rst_all_n ),
        .i_CLK      (i_CLK     ),
        .i_CEN      (cen       ),
        .REG_BUS    (PBUS1_RTC ),
        .i_EXTAL2   (i_EXTAL2  ),
        .o_RTCCLK   (rtcclk    ),
        .o_RTC_TICK (rtc_tick  ),
        .o_RTC_REQ  (rtc_req   )
    );

    ioport u_ioport (
        .i_POR_n  (rst_por_n ),
        .i_CLK    (i_CLK     ),
        .i_CEN    (cen       ),
        .REG_BUS  (PBUS2_PORT),
        .i_PTA_I  (8'hFF     ), .o_PTA_O(), .o_PTA_OE(), .o_PTA_PU(),
        .i_PTB_I  (8'hFF     ), .o_PTB_O(), .o_PTB_OE(), .o_PTB_PU(),
        .i_PTC_I  (i_PTC_I   ), .o_PTC_O(), .o_PTC_OE(), .o_PTC_PU(),
        .i_PTD_I  (8'hFF     ), .o_PTD_O(o_PTD_O), .o_PTD_OE(o_PTD_OE), .o_PTD_PU(),
        .i_PTE_I  (i_PTE_I   ), .o_PTE_O(o_PTE_O), .o_PTE_OE(o_PTE_OE), .o_PTE_PU(),
        .i_PTF_I  (i_PTF_I   ), .o_PTF_PU(),
        .i_PTG_I  (8'hFF     ), .o_PTG_PU(),
        .i_PTH_I  (i_PTH_I   ), .o_PTH_O(), .o_PTH_OE(), .o_PTH_PU(),
        .i_PTJ_I  (8'hFF     ), .o_PTJ_O(), .o_PTJ_OE(), .o_PTJ_PU(),
        .i_PTK_I  (8'hFF     ), .o_PTK_O(), .o_PTK_OE(), .o_PTK_PU(),
        .i_PTL_I  (8'hFF     ),
        .i_SCPT_I (i_SCPT_I  ), .o_SCPT_O(), .o_SCPT_OE(), .o_SCPT_PU(),
        .o_PH7_FN (),
        .o_PC_FN  (),
        .o_PD_FN  ()
    );

    intc u_intc (
        .i_RST_n     (rst_all_n                  ),
        .i_CLK       (i_CLK                      ),
        .i_CEN       (cen                        ),
        .i_PERI_PCEN (peri_pcen                  ),
        .REG_HI      (IBUS2_INTC_HI              ),
        .REG_LO      (IBUS2_INTC_LO              ),
        .i_NMI       (i_NMI                      ),
        .i_IRQ       ({i_SCPT_I[7], i_PTH_I[4:0]}),
        .i_IRLS      (i_PTF_I[3:0]               ),
        .i_PINT      ({i_PTF_I, i_PTC_I}         ),
        .i_ITI_REQ   (iti_req                    ),
        .i_TMU_REQ   (tmu_req                    ),
        .i_RTC_REQ   (rtc_req                    ),
        .i_SCI_REQ   (4'd0                       ),
        .i_SCIF_REQ  ({1'b0, i_SCIF_IRQ, 2'b00}  ),
        .i_IRDA_REQ  (4'd0                       ),
        .i_DMAC_REQ  (4'd0                       ),
        .i_REF_REQ   (2'd0                       ),
        .i_ADC_REQ   (i_ADC_IRQ                  ),
        .i_UDI_REQ   (1'b0                       ),
        .o_NMI_VALID (nmi_valid                  ),
        .o_NMI_BLMSK (nmi_blmsk                  ),
        .o_NMI_EDGE  (                           ),
        .o_INT_VALID (int_valid                  ),
        .o_INT_LEVEL (int_level                  ),
        .o_INT_CODE  (int_code                   ),
        .i_INT_ACK   (int_ack                    ),
        .i_NMI_ACK   (nmi_ack                    )
    );

endmodule

`default_nettype wire
