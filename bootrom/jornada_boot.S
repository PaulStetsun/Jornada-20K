/* Jornada-20K SH7709S cold-start and SDRAM validation ROM.
 *
 * Configures the native SH7709S BSC for the Tang Nano 20K 64-Mbit x32
 * SDRAM. It then writes distinct signatures to selected row/bank addresses
 * before reading them back, which detects address aliasing. Additional byte
 * and half-word tests verify big-endian lane strobes / DQM behaviour.
 *
 * Reset PC: uncached P2 alias 0xA0000000 (area-0 ROM, physical offset 0).
 * Area-3 SDRAM P2 alias: 0xAC000000 (8 MiB).
 * PASS loop: 0x000007F0. FAIL loop: 0x000007F8.
 */

        .section .text.boot
        .balign 4
        .global _start
_start:
        /* The hardware POR already holds the CPU for about 19 ms.
         * Add a conservative delay before programming the BSC/SDRAM.
         */
        mov     #127, r2
.Lpower_outer:
        mov     #127, r3
.Lpower_inner:
        dt      r3
        bf      .Lpower_inner
        dt      r2
        bf      .Lpower_outer

        /* BCR1: DRAMTP=010, synchronous SDRAM in Area 3 only. */
        mov.l   .Lbcr1_addr, r0
        mov.l   .Lbcr1_value, r1
        mov.w   r1, @r0

        /* BCR2: 32-bit SDRAM data bus. */
        mov.l   .Lbcr2_addr, r0
        mov.l   .Lbcr2_value, r1
        mov.w   r1, @r0

        /* WCR1/WCR2: conservative bus profile, Area-3 CAS latency = 2. */
        mov.l   .Lwcr1_addr, r0
        mov.l   .Lwcr1_value, r1
        mov.w   r1, @r0
        mov.l   .Lwcr2_addr, r0
        mov.l   .Lwcr2_value, r1
        mov.w   r1, @r0

        /* Refresh: CKIO/4, RTCOR=62 => 63 ticks.
         * 63 * 4 / 32.4 MHz = 7.778 us, below 7.8125 us.
         */
        mov.l   .Lrtcor_addr, r0
        mov.l   .Lrtcor_value, r1
        mov.w   r1, @r0
        mov.l   .Lrtcnt_addr, r0
        mov.l   .Lrtcnt_value, r1
        mov.w   r1, @r0
        mov.l   .Lrtcsr_addr, r0
        mov.l   .Lrtcsr_value, r1
        mov.w   r1, @r0

        /*
         * MCR: TPC=2, RCD=2, TRWL=2, TRAS=4, RASD=0, AMX=0111,
         * RFSH=1, RMODE=0. AMX=0111 maps 2K rows x 256 columns x 4 banks
         * on the 32-bit SDRAM data bus.
         */
        mov.l   .Lmcr_addr, r0
        mov.l   .Lmcr_value, r1
        mov.w   r1, @r0

        /* Wait over 100 us and at least eight auto-refresh intervals. */
        mov     #127, r2
.Lrefresh_outer:
        mov     #127, r3
.Lrefresh_inner:
        dt      r3
        bf      .Lrefresh_inner
        dt      r2
        bf      .Lrefresh_outer

        /* 32-bit, sequential, burst-read/single-write, BL=1, CL=2.
         * The BSC issues PRECHARGE ALL then MRS for this Area-3 SDMR access.
         */
        mov.l   .Lsdmr3_addr, r0
        mov     #0, r1
        mov.b   r1, @r0

        /* Uncached P2 alias of the 8-MiB Area-3 SDRAM window. */
        mov.l   .Lsdram_base, r6

        /* Pass 1: write distinct words to all selected row/bank locations. */
        mova    .Ltest_pairs, r0
        mov     r0, r4
        mov     #10, r5
.Lwrite_patterns:
        mov.l   @r4+, r0
        add     r6, r0
        mov.l   @r4+, r1
        mov.l   r1, @r0
        dt      r5
        bf      .Lwrite_patterns

        /* Pass 2: read every location after all writes have completed.
         * Address aliasing now causes at least one signature mismatch.
         */
        mova    .Ltest_pairs, r0
        mov     r0, r4
        mov     #10, r5
.Lverify_patterns:
        mov.l   @r4+, r0
        add     r6, r0
        mov.l   @r4+, r1
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lverify_next
        bra     .Lboot_fail
        nop
.Lverify_next:
        dt      r5
        bf      .Lverify_patterns

        /* Byte-lane test: big-endian bytes must read back as 0x11223344. */
        mov.l   .Loff_byte_test, r0
        add     r6, r0
        mov     #0x11, r1
        mov.b   r1, @r0
        add     #1, r0
        mov     #0x22, r1
        mov.b   r1, @r0
        add     #1, r0
        mov     #0x33, r1
        mov.b   r1, @r0
        add     #1, r0
        mov     #0x44, r1
        mov.b   r1, @r0
        mov.l   .Loff_byte_test, r0
        add     r6, r0
        mov.l   @r0, r2
        mov.l   .Lexpect_byte_test, r1
        cmp/eq  r1, r2
        bt      .Lbyte_test_ok
        bra     .Lboot_fail
        nop
.Lbyte_test_ok:

        /* Half-word lane test: 0x5566 + 0x7788 -> 0x55667788. */
        mov.l   .Loff_half_test, r0
        add     r6, r0
        mov.l   .Lexpect_half_test, r1
        swap.w  r1, r1
        mov.w   r1, @r0
        swap.w  r1, r1
        add     #2, r0
        mov.w   r1, @r0
        mov.l   .Loff_half_test, r0
        add     r6, r0
        mov.l   @r0, r2
        mov.l   .Lexpect_half_test, r1
        cmp/eq  r1, r2
        bt      .Lhalf_test_ok
        bra     .Lboot_fail
        nop
.Lhalf_test_ok:
        bra     .Lboot_pass
        nop

        .balign 4
.Lbcr1_addr:          .long 0xFFFFFF60
.Lbcr1_value:         .long 0x00000008
.Lbcr2_addr:          .long 0xFFFFFF62
.Lbcr2_value:         .long 0x00003FF0
.Lwcr1_addr:          .long 0xFFFFFF64
.Lwcr1_value:         .long 0x00003FF3
.Lwcr2_addr:          .long 0xFFFFFF66
.Lwcr2_value:         .long 0x0000FFDF
.Lmcr_addr:           .long 0xFFFFFF68
.Lmcr_value:          .long 0x0000563C
.Lrtcsr_addr:         .long 0xFFFFFF6E
.Lrtcsr_value:        .long 0x0000A508
.Lrtcnt_addr:         .long 0xFFFFFF70
.Lrtcnt_value:        .long 0x0000A500
.Lrtcor_addr:         .long 0xFFFFFF72
.Lrtcor_value:        .long 0x0000A53E
.Lsdmr3_addr:         .long 0xFFFFE880
.Lsdram_base:         .long 0xAC000000
.Loff_byte_test:      .long 0x00000100
.Lexpect_byte_test:   .long 0x11223344
.Loff_half_test:      .long 0x00000104
.Lexpect_half_test:   .long 0x55667788

        /* Test vector table: byte offset, unique data signature. */
.Ltest_pairs:
        .long 0x00000000, 0xA55A3CC3
        .long 0x000003FC, 0x5AA5C33C
        .long 0x00000400, 0xC001D00D
        .long 0x000007FC, 0x0BADF00D
        .long 0x00000800, 0xDEADBEEF
        .long 0x001FFFFC, 0x12345678
        .long 0x00200000, 0x87654321
        .long 0x00400000, 0x0FF00FF0
        .long 0x00600000, 0x55AA55AA
        .long 0x007FFFFC, 0xAA55AA55

        /*
         * Fixed boot configuration signature block. This is diagnostic data,
         * not executable code; the ROM testbench checks it at fixed addresses.
         */
        .org 0x7E0
        .long 0x00000008       /* BCR1: Area-3 SDRAM */
        .long 0x00003FF0       /* BCR2: 32-bit data path */
        .long 0x0000563C       /* MCR: AMX=0111, refresh, timings */
        .long 0x0000A53E       /* RTCOR: 63 CKIO/4 ticks */

        /*
         * Fixed SDRAM-success marker. The board latches the fetch at 0x7F0
         * so LED0 confirms physical memory tests completed. The branch enters
         * the second-stage CE loader appended at 0x800.
         */
        .org 0x7F0
.Lboot_pass:
        bra     .Lce_loader_entry
        nop

        /* Fixed failure marker remains at 0x7F8 for the status LED. */
        .org 0x7F8
.Lboot_fail:
        bra     .Lboot_fail
        nop

        /*
         * Second stage: run from the Area-0 ROM, use the top 64 KiB of SDRAM
         * as stack/workspace, load the CE image below 0xAC7F0000, then jump
         * to the MSBIN execution address. The returned result struct begins
         * at 0xAC7F0000; the CE image may not overwrite that reserved area.
         */
        .org 0x800
.Lce_loader_entry:
        mov.l   .Lloader_stack, r15
        mov.l   .Lloader_timeout, r4
        mov.l   .Lloader_result, r5
        mov.l   .Lloader_function, r0
        jsr     @r0
        nop
        tst     r0, r0
        bt      .Lce_loader_ok
        bra     .Lboot_fail
        nop

.Lce_loader_ok:
        mov.l   .Lloader_result, r1
        mov.l   @r1, r0
        jmp     @r0
        nop

        .balign 4
.Lloader_stack:     .long 0xAC800000
.Lloader_timeout:   .long 10000000
.Lloader_result:    .long 0xAC7F0000
.Lloader_function:  .long sh7709_load_ce_msbin_from_manifest
