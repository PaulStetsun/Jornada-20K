#!/usr/bin/env python3
"""
Generates a small SH-3 Little-Endian test payload (sd_files/WINCE.BIN)
that the Jornada-20K Boot ROM loads from the FAT16 MicroSD card into SDRAM
at 0xAC000000 and executes.

When WINCE.BIN runs from SDRAM, it paints a Windows CE 2.0 boot splash
banner (blue header + animated color progress bar) directly into the
HD64461 640x240 framebuffer (0xB2000000) and prints "SD-BOOT OK!\r\n"
on UART 115200, proving the complete MicroSD FAT16 -> SDRAM -> SH-3 boot path.
"""
from __future__ import annotations
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_jornada_rom import SH3Asm

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "sd_files"
OUT_BIN = OUT_DIR / "WINCE.BIN"


def build_sd_payload() -> bytes:
    a = SH3Asm(0xAC000000)

    FB_BASE = 0xB2000000
    HD_UART = 0xB0008000
    SD_BASE = 0xB4000000

    a.label("_start")
    a.mov_l_lit(HD_UART, 11)
    for ch in b"SD-BOOT OK!\r\n":
        a.mov_imm(ch, 4)
        a.bsr("uart_putc")
        a.nop()

    # Fill 640x240 framebuffer with Dark Blue (palette index 4) to clearly
    # distinguish SD-loaded execution from the built-in teal boot ROM screen!
    a.mov_l_lit(FB_BASE, 4)
    a.mov_l_lit(0x04040404, 5)
    a.mov_l_lit(38400, 6)
    a.label("fill_blue")
    a.mov_l_store(5, 4)
    a.add_imm(4, 4)
    a.dt(6)
    a.bf("fill_blue")
    a.nop()

    # Draw classic Windows 4-color logo squares in the center (x=280..360, y=60..140)
    # Red (9), Green (10), Blue (12), Yellow (11)
    squares = [
        (280, 60,  36, 36, 9),
        (322, 60,  36, 36, 10),
        (280, 102, 36, 36, 12),
        (322, 102, 36, 36, 11),
    ]
    for x, y, w, h, col in squares:
        a.mov_l_lit(x, 4); a.mov_l_lit(y, 5); a.mov_l_lit(w, 6); a.mov_l_lit(h, 7)
        a.mov_imm(col, 0)
        a.bsr("draw_rect")
        a.nop()

    # Draw white progress bar frame (x=160..480, y=170..188)
    a.mov_l_lit(160, 4); a.mov_l_lit(170, 5); a.mov_l_lit(320, 6); a.mov_l_lit(18, 7)
    a.mov_imm(15, 0)
    a.bsr("draw_rect")
    a.nop()

    # Animated cyan progress bar loop inside SDRAM + live mouse paint!
    a.mov_l_lit(164, 12)            # r12 = bar_x
    a.label("anim_loop")
    a.mov(12, 4); a.mov_l_lit(174, 5); a.mov_imm(12, 6); a.mov_imm(10, 7)
    a.mov_imm(14, 0)                # Cyan block
    a.bsr("draw_rect")
    a.nop()

    # Small delay
    a.mov_l_lit(250000, 8)
    a.label("delay")
    a.dt(8)
    a.bf("delay")
    a.nop()

    a.add_imm(16, 12)
    a.mov_l_lit(468, 2)
    a.cmp_hs(2, 12)
    a.bf("anim_loop")
    a.nop()

    # Clear progress bar interior and repeat
    a.mov_l_lit(164, 4); a.mov_l_lit(174, 5); a.mov_l_lit(312, 6); a.mov_l_lit(10, 7)
    a.mov_imm(15, 0)
    a.bsr("draw_rect")
    a.nop()
    a.mov_l_lit(164, 12)
    a.bra("anim_loop")
    a.nop()

    a.flush_literals()

    a.label("uart_putc")
    a.label("uart_wait")
    a.mov_l_lit(10, 1); a.add(11, 1)
    a.mov_b_load(1, 0)
    a.tst_imm_r0(0x20)
    a.bt("uart_wait")
    a.nop()
    a.mov_b_store(4, 11)
    a.rts()
    a.nop()

    a.label("draw_rect")
    a.mov_l_lit(640, 1)
    a.mul_l(5, 1); a.sts_macl(2)
    a.add(4, 2)
    a.mov_l_lit(FB_BASE, 3)
    a.add(3, 2)
    a.label("rect_row")
    a.mov(2, 3)
    a.mov(6, 1)
    a.label("rect_col")
    a.mov_b_store(0, 3)
    a.add_imm(1, 3)
    a.dt(1)
    a.bf("rect_col")
    a.nop()
    a.mov_l_lit(640, 1)
    a.add(1, 2)
    a.dt(7)
    a.bf("rect_row")
    a.nop()
    a.rts()
    a.nop()

    a.flush_literals()
    return a.resolve()


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    data = build_sd_payload()
    # Pad to 512-byte sector boundary
    rem = len(data) % 512
    if rem:
        data += bytes(512 - rem)
    OUT_BIN.write_bytes(data)
    print(f"Created {OUT_BIN} ({len(data)} bytes)")


if __name__ == "__main__":
    main()
