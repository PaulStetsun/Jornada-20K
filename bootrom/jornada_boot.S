/* Jornada-20K SH7709S cold-start ROM.
 *
 * Configures the native SH7709S BSC for the Tang Nano 20K 64-Mbit x32
 * SDRAM, enables refresh, issues the SDRAM mode-register command, then
 * performs read/write checks at row, bank and top-of-memory boundaries.
 *
 * The FPGA holds the CPU in reset for about 19 ms before releasing it.
 * This routine adds a conservative delay before starting the SDRAM sequence.
 * The reset PC is the uncached P2 alias 0xA0000000 of area-0 boot ROM.
 */

        .section .text
        .balign 4
        .global _start
_start:
        /* Extra power-on idle margin. */
        mov     #127, r2
.Lpower_outer:
        mov     #127, r3
.Lpower_inner:
        dt      r3
        bf      .Lpower_inner
        dt      r2
        bf      .Lpower_outer

        /* BCR1: DRAMTP=010, Area 3 = synchronous SDRAM. */
        mov.l   .Lbcr1_addr, r0
        mov.l   .Lbcr1_value, r1
        mov.w   r1, @r0

        /* BCR2: 32-bit SDRAM data bus (default 0x3FF0). */
        mov.l   .Lbcr2_addr, r0
        mov.l   .Lbcr2_value, r1
        mov.w   r1, @r0

        /* WCR1/WCR2: conservative default wait-state profile, Area-3 CAS=2. */
        mov.l   .Lwcr1_addr, r0
        mov.l   .Lwcr1_value, r1
        mov.w   r1, @r0
        mov.l   .Lwcr2_addr, r0
        mov.l   .Lwcr2_value, r1
        mov.w   r1, @r0

        /* Refresh timer: CKIO/4, 63 ticks -> about 7.78 us at CKIO=32.4 MHz.
         * This is a <=7.8125 us interval for an 8192-refresh/64-ms SDRAM.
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
         * MCR: TPC=2, RCD=2, TRWL=1, TRAS=4, RASD=0, AMX=0111,
         * RFSH=1, RMODE=0. AMX=0111 describes the Tang Nano 20K SiP's
         * 2K-row x 256-column x 4-bank x 32-bit geometry.
         */
        mov.l   .Lmcr_addr, r0
        mov.l   .Lmcr_value, r1
        mov.w   r1, @r0

        /*
         * Allow at least eight startup auto-refresh cycles before MRS.
         * This nested delay is intentionally much longer than 100 us.
         */
        mov     #127, r2
.Lrefresh_outer:
        mov     #127, r3
.Lrefresh_inner:
        dt      r3
        bf      .Lrefresh_inner
        dt      r2
        bf      .Lrefresh_outer

        /*
         * 32-bit SDRAM, burst-read/single-write, CL=2, sequential, BL=1.
         * For 32-bit mode, CL=2 is programmed through Area-3 SDMR address
         * 0xFFFFE880. The BSC emits PALL followed by MRS for this access.
         */
        mov.l   .Lsdmr3_addr, r0
        mov     #0, r1
        mov.b   r1, @r0

        /* Uncached P2 alias of the 8-MiB Area-3 SDRAM window. */
        mov.l   .Lsdram_base, r6

        /* Address 0, first word. */
        mov.l   .Loff_0, r0
        add     r6, r0
        mov.l   .Lpat_0, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_0
        bra     .Lboot_fail
        nop
.Lok_0:

        /* Last word in row 0 and first word in row 1. */
        mov.l   .Loff_row0_end, r0
        add     r6, r0
        mov.l   .Lpat_1, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_1
        bra     .Lboot_fail
        nop
.Lok_1:
        mov.l   .Loff_row1_start, r0
        add     r6, r0
        mov.l   .Lpat_2, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_2
        bra     .Lboot_fail
        nop
.Lok_2:

        /* Row 1 end and row 2 start. */
        mov.l   .Loff_row1_end, r0
        add     r6, r0
        mov.l   .Lpat_3, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_3
        bra     .Lboot_fail
        nop
.Lok_3:
        mov.l   .Loff_row2_start, r0
        add     r6, r0
        mov.l   .Lpat_4, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_4
        bra     .Lboot_fail
        nop
.Lok_4:

        /* Last word of bank 0 and first words of banks 1, 2 and 3. */
        mov.l   .Loff_bank0_end, r0
        add     r6, r0
        mov.l   .Lpat_5, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_5
        bra     .Lboot_fail
        nop
.Lok_5:
        mov.l   .Loff_bank1, r0
        add     r6, r0
        mov.l   .Lpat_6, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_6
        bra     .Lboot_fail
        nop
.Lok_6:
        mov.l   .Loff_bank2, r0
        add     r6, r0
        mov.l   .Lpat_7, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_7
        bra     .Lboot_fail
        nop
.Lok_7:
        mov.l   .Loff_bank3, r0
        add     r6, r0
        mov.l   .Lpat_8, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_8
        bra     .Lboot_fail
        nop
.Lok_8:

        /* Final SDRAM word: byte address 0x007FFFFC. */
        mov.l   .Loff_last, r0
        add     r6, r0
        mov.l   .Lpat_9, r1
        mov.l   r1, @r0
        mov.l   @r0, r2
        cmp/eq  r1, r2
        bt      .Lok_9
        bra     .Lboot_fail
        nop
.Lok_9:
        bra     .Lboot_pass
        nop

        /* All PC-relative longword literals are placed before the fixed
         * status-vector slots so every MOV.L displacement stays in range.
         */
        .balign 4
.Lbcr1_addr:        .long 0xFFFFFF60
.Lbcr1_value:       .long 0x00000008
.Lbcr2_addr:        .long 0xFFFFFF62
.Lbcr2_value:       .long 0x00003FF0
.Lwcr1_addr:        .long 0xFFFFFF64
.Lwcr1_value:       .long 0x00003FF3
.Lwcr2_addr:        .long 0xFFFFFF66
.Lwcr2_value:       .long 0x0000FFDF
.Lmcr_addr:         .long 0xFFFFFF68
.Lmcr_value:        .long 0x0000523C
.Lrtcsr_addr:       .long 0xFFFFFF6E
.Lrtcsr_value:      .long 0x0000A508
.Lrtcnt_addr:       .long 0xFFFFFF70
.Lrtcnt_value:      .long 0x0000A500
.Lrtcor_addr:       .long 0xFFFFFF72
.Lrtcor_value:      .long 0x0000A53F
.Lsdmr3_addr:       .long 0xFFFFE880
.Lsdram_base:       .long 0xAC000000
.Loff_0:            .long 0x00000000
.Loff_row0_end:     .long 0x000003FC
.Loff_row1_start:   .long 0x00000400
.Loff_row1_end:     .long 0x000007FC
.Loff_row2_start:   .long 0x00000800
.Loff_bank0_end:    .long 0x001FFFFC
.Loff_bank1:        .long 0x00200000
.Loff_bank2:        .long 0x00400000
.Loff_bank3:        .long 0x00600000
.Loff_last:         .long 0x007FFFFC
.Lpat_0:            .long 0xA55A3CC3
.Lpat_1:            .long 0x5AA5C33C
.Lpat_2:            .long 0xC001D00D
.Lpat_3:            .long 0x0BADF00D
.Lpat_4:            .long 0xDEADBEEF
.Lpat_5:            .long 0x12345678
.Lpat_6:            .long 0x87654321
.Lpat_7:            .long 0x0FF00FF0
.Lpat_8:            .long 0x55AA55AA
.Lpat_9:            .long 0xAA55AA55

        /* Status sentinels are at fixed byte offsets. The top-level
         * decodes the current area-0 instruction fetch for the LEDs.
         */
        .org 0x7F0
.Lboot_pass:
        bra     .Lboot_pass
        nop
        .org 0x7F8
.Lboot_fail:
        bra     .Lboot_fail
        nop
