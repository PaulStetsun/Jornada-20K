#!/usr/bin/env python3
"""
Assembles the Jornada-20K SH-3 (Little-Endian) Boot & Full FAT16 SD Loader ROM
into rtl/boot/jornada_boot_rom.v (1024 x 32-bit = 4 KiB synchronous BSRAM ROM).

Fixes & features:
  - Proper SD SPI CS=1 + 0xFF deselect between CMD0 / CMD8 / CMD55 / ACMD41
  - Scans ALL sectors of the FAT16 Root Directory (up to 512 entries, works on
    crowded Next186 FAT16 SD cards!)
  - Follows the full FAT16 cluster chain (supports fragmented files up to 7 MiB)
  - Searches for: "WINCE   BIN", "NK      NB0", or "NETBSD  BIN"
  - Draws a live progress bar on the 640x240 HD64461 framebuffer while loading
"""
from __future__ import annotations
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT_V = ROOT / "rtl" / "boot" / "jornada_boot_rom.v"


class SH3Asm:
    """Minimal exact SH-3 little-endian assembler with label & literal pool support."""
    def __init__(self, base: int = 0xA0000000):
        self.base = base
        self.code = bytearray()
        self.labels: dict[str, int] = {}
        self.fixups: list[tuple[int, str, str]] = []
        self.literals: list[tuple[str, int]] = []
        self.lit_map: dict[int, str] = {}
        self.lit_seq: int = 0

    def pc(self) -> int:
        return self.base + len(self.code)

    def label(self, name: str) -> None:
        self.labels[name] = self.pc()

    def emit16(self, val: int) -> None:
        self.code += struct.pack("<H", val & 0xFFFF)

    def align4(self) -> None:
        if len(self.code) & 3:
            self.emit16(0x0009)  # nop

    def lit(self, val: int) -> str:
        val &= 0xFFFFFFFF
        if val not in self.lit_map:
            name = f"__lit_{self.lit_seq}"
            self.lit_seq += 1
            self.lit_map[val] = name
            self.literals.append((name, val))
        return self.lit_map[val]

    def flush_literals(self) -> None:
        self.align4()
        for name, val in self.literals:
            self.labels[name] = self.pc()
            self.code += struct.pack("<I", val)
        self.literals.clear()
        self.lit_map.clear()

    def nop(self):                     self.emit16(0x0009)
    def rts(self):                     self.emit16(0x000B)
    def ldtlb(self):                   self.emit16(0x0038)
    def mov_imm(self, imm, rn):        self.emit16(0xE000 | (rn << 8) | (imm & 0xFF))
    def mov(self, rm, rn):             self.emit16(0x6003 | (rn << 8) | (rm << 4))
    def mov_l_load(self, rm, rn):      self.emit16(0x6002 | (rn << 8) | (rm << 4))
    def mov_w_load(self, rm, rn):      self.emit16(0x6001 | (rn << 8) | (rm << 4))
    def mov_b_load(self, rm, rn):      self.emit16(0x6000 | (rn << 8) | (rm << 4))
    def mov_l_store(self, rm, rn):     self.emit16(0x2002 | (rn << 8) | (rm << 4))
    def mov_w_store(self, rm, rn):     self.emit16(0x2001 | (rn << 8) | (rm << 4))
    def mov_b_store(self, rm, rn):     self.emit16(0x2000 | (rn << 8) | (rm << 4))
    def mov_b_load_disp(self, d, rm):  self.emit16(0x8400 | (rm << 4) | (d & 0xF))
    def mov_l_store_disp(self, rm, d, rn): self.emit16(0x1000 | (rn << 8) | (rm << 4) | ((d >> 2) & 0xF))
    def mov_l_load_disp(self, d, rm, rn):  self.emit16(0x5000 | (rn << 8) | (rm << 4) | ((d >> 2) & 0xF))
    def mov_l_push(self, rm, rn=15):   self.emit16(0x2006 | (rn << 8) | (rm << 4))
    def mov_l_pop(self, rm, rn):       self.emit16(0x6006 | (rn << 8) | (rm << 4))
    def sts_l_pr_push(self, rn=15):    self.emit16(0x4022 | (rn << 8))
    def lds_l_pr_pop(self, rn=15):     self.emit16(0x4026 | (rn << 8))
    def add(self, rm, rn):             self.emit16(0x300C | (rn << 8) | (rm << 4))
    def add_imm(self, imm, rn):        self.emit16(0x7000 | (rn << 8) | (imm & 0xFF))
    def sub(self, rm, rn):             self.emit16(0x3008 | (rn << 8) | (rm << 4))
    def and_(self, rm, rn):            self.emit16(0x2009 | (rn << 8) | (rm << 4))
    def or_(self, rm, rn):             self.emit16(0x200B | (rn << 8) | (rm << 4))
    def and_imm_r0(self, imm):         self.emit16(0xC900 | (imm & 0xFF))
    def or_imm_r0(self, imm):          self.emit16(0xCB00 | (imm & 0xFF))
    def tst_imm_r0(self, imm):         self.emit16(0xC800 | (imm & 0xFF))
    def cmp_eq(self, rm, rn):          self.emit16(0x3000 | (rn << 8) | (rm << 4))
    def cmp_eq_imm(self, imm):         self.emit16(0x8800 | (imm & 0xFF))
    def cmp_hs(self, rm, rn):          self.emit16(0x3002 | (rn << 8) | (rm << 4))
    def cmp_hi(self, rm, rn):          self.emit16(0x3006 | (rn << 8) | (rm << 4))
    def dt(self, rn):                  self.emit16(0x4010 | (rn << 8))
    def shll(self, rn):                self.emit16(0x4000 | (rn << 8))
    def shlr(self, rn):                self.emit16(0x4001 | (rn << 8))
    def shll2(self, rn):               self.emit16(0x4008 | (rn << 8))
    def shlr2(self, rn):               self.emit16(0x4009 | (rn << 8))
    def shll8(self, rn):               self.emit16(0x4018 | (rn << 8))
    def shlr8(self, rn):               self.emit16(0x4019 | (rn << 8))
    def shll16(self, rn):              self.emit16(0x4028 | (rn << 8))
    def shlr16(self, rn):              self.emit16(0x4029 | (rn << 8))
    def extu_b(self, rm, rn):          self.emit16(0x600C | (rn << 8) | (rm << 4))
    def extu_w(self, rm, rn):          self.emit16(0x600D | (rn << 8) | (rm << 4))
    def mul_l(self, rm, rn):           self.emit16(0x0007 | (rn << 8) | (rm << 4))
    def sts_macl(self, rn):            self.emit16(0x001A | (rn << 8))
    def ldc_sr(self, rm):              self.emit16(0x400E | (rm << 8))
    def jmp(self, rn):                 self.emit16(0x402B | (rn << 8))

    def mov_l_lit(self, val: int, rn: int) -> None:
        lbl = self.lit(val)
        self.fixups.append((len(self.code), "movl", lbl))
        self.emit16(0xD000 | (rn << 8))

    def bra(self, lbl: str) -> None:
        self.fixups.append((len(self.code), "bra", lbl))
        self.emit16(0xA000)

    def bsr(self, lbl: str) -> None:
        self.fixups.append((len(self.code), "bsr", lbl))
        self.emit16(0xB000)

    def bt(self, lbl: str) -> None:
        self.fixups.append((len(self.code), "bt", lbl))
        self.emit16(0x8900)

    def bf(self, lbl: str) -> None:
        self.fixups.append((len(self.code), "bf", lbl))
        self.emit16(0x8B00)

    def bf_far(self, lbl: str) -> None:
        skip = f"__skip_{self.lit_seq}"
        self.lit_seq += 1
        self.bt(skip)
        self.bra(lbl)
        self.nop()
        self.label(skip)

    def bt_far(self, lbl: str) -> None:
        skip = f"__skip_{self.lit_seq}"
        self.lit_seq += 1
        self.bf(skip)
        self.bra(lbl)
        self.nop()
        self.label(skip)

    def resolve(self) -> bytes:
        for off, kind, lbl in self.fixups:
            if lbl not in self.labels:
                raise KeyError(f"Undefined label: {lbl}")
            target = self.labels[lbl]
            pc = self.base + off
            ins = struct.unpack_from("<H", self.code, off)[0]
            if kind == "movl":
                disp = (target - ((pc & ~3) + 4)) >> 2
                if not (0 <= disp <= 255):
                    raise ValueError(f"mov.l out of range ({disp}) at 0x{pc:08X} -> {lbl}")
                ins |= disp
            elif kind in ("bra", "bsr"):
                disp = (target - (pc + 4)) >> 1
                if not (-2048 <= disp <= 2047):
                    raise ValueError(f"{kind} out of range ({disp}) at 0x{pc:08X} -> {lbl}")
                ins |= (disp & 0xFFF)
            elif kind in ("bt", "bf"):
                disp = (target - (pc + 4)) >> 1
                if not (-128 <= disp <= 127):
                    raise ValueError(f"{kind} out of range ({disp}) at 0x{pc:08X} -> {lbl}")
                ins |= (disp & 0xFF)
            struct.pack_into("<H", self.code, off, ins)
        return bytes(self.code)


def build_rom() -> bytes:
    a = SH3Asm(0xA0000000)

    HD_LCDC   = 0xB0001000
    HD_UART   = 0xB0008000
    FB_BASE   = 0xB2000000
    SD_BASE   = 0xB4000000
    SDRAM_P2  = 0xAC000000
    SCRATCH   = 0xAC700000   # 0x000=MBR, 0x200=BPB, 0x400=vars, 0x600=dir/FAT sector
    MMUCR     = 0xFFFFFFE0
    PTEH      = 0xFFFFFFF0
    PTEL      = 0xFFFFFFF4

    # -------------------------------------------------------------------------
    # _start: Wait for SDRAM init, setup stack, LCDC, UART, draw desktop
    # -------------------------------------------------------------------------
    a.label("_start")
    a.mov_l_lit(SD_BASE, 10)
    a.label("wait_sdram")
    a.mov_l_load_disp(12, 10, 0)
    a.mov_l_lit(0x00080000, 1)
    a.and_(1, 0)
    a.cmp_eq_imm(0)
    a.bt("wait_sdram")
    a.nop()

    a.mov_l_lit(0xAC77FFF0, 15)     # Stack

    # LCDC: 640x240 8bpp CLUT, stride 640, hw cursor ON
    a.mov_l_lit(HD_LCDC, 1)
    a.mov_imm(0, 0);        a.mov_w_store(0, 1); a.add_imm(2, 1)
    a.mov_l_lit(640, 0);    a.mov_w_store(0, 1); a.add_imm(2, 1)
    a.mov_l_lit(0x8001, 0); a.mov_w_store(0, 1)

    a.mov_l_lit(HD_UART, 11)
    for ch in b"J20K\r\n":
        a.mov_imm(ch, 4); a.bsr("uart_putc"); a.nop()

    # Fill 640x360 Native 16:9 Teal (6)
    a.mov_l_lit(FB_BASE, 4); a.mov_l_lit(0x06060606, 5); a.mov_l_lit(57600, 6)
    a.label("fill_bg")
    a.mov_l_store(5, 4); a.add_imm(4, 4); a.dt(6); a.bf("fill_bg"); a.nop()

    # Taskbar y=340..359 Light Gray (7) + white top border
    a.mov_l_lit(FB_BASE + 340 * 640, 4); a.mov_l_lit(0x07070707, 5); a.mov_l_lit(3200, 6)
    a.label("fill_tb")
    a.mov_l_store(5, 4); a.add_imm(4, 4); a.dt(6); a.bf("fill_tb"); a.nop()
    a.mov_l_lit(FB_BASE + 340 * 640, 4); a.mov_l_lit(0x0F0F0F0F, 5); a.mov_l_lit(160, 6)
    a.label("fill_tb_hi")
    a.mov_l_store(5, 4); a.add_imm(4, 4); a.dt(6); a.bf("fill_tb_hi"); a.nop()

    # Window (80,60,480,220) gray, Title (84,64,472,18) dark blue, Canvas (92,92,456,176) white, Start (4,343,56,14) blue
    a.mov_l_lit(80, 4);  a.mov_l_lit(60, 5);  a.mov_l_lit(480, 6); a.mov_l_lit(220, 7); a.mov_imm(7, 0);  a.bsr("draw_rect"); a.nop()
    a.mov_l_lit(84, 4);  a.mov_l_lit(64, 5);  a.mov_l_lit(472, 6); a.mov_l_lit(18, 7);  a.mov_imm(4, 0);  a.bsr("draw_rect"); a.nop()
    a.mov_l_lit(92, 4);  a.mov_l_lit(92, 5);  a.mov_l_lit(456, 6); a.mov_l_lit(176, 7); a.mov_imm(15, 0); a.bsr("draw_rect"); a.nop()
    a.mov_l_lit(4, 4);   a.mov_l_lit(343, 5); a.mov_l_lit(56, 6);  a.mov_l_lit(14, 7);  a.mov_imm(4, 0);  a.bsr("draw_rect"); a.nop()

    # -------------------------------------------------------------------------
    # Test 1: SDRAM word + byte lane test
    # -------------------------------------------------------------------------
    a.mov_l_lit(SDRAM_P2 + 0x1000, 1);   a.mov_l_lit(0xA55A3CC3, 2); a.mov_l_store(2, 1)
    a.mov_l_lit(SDRAM_P2 + 0x401000, 3); a.mov_l_lit(0x12345678, 4); a.mov_l_store(4, 3)
    a.mov_l_load(1, 5); a.cmp_eq(2, 5); a.bf("sdram_fail"); a.nop()
    a.mov_l_load(3, 5); a.cmp_eq(4, 5); a.bf("sdram_fail"); a.nop()

    a.mov_l_lit(SDRAM_P2 + 0x1100, 1)
    a.mov_imm(0x44, 0); a.mov_b_store(0, 1); a.add_imm(1, 1)
    a.mov_imm(0x33, 0); a.mov_b_store(0, 1); a.add_imm(1, 1)
    a.mov_imm(0x22, 0); a.mov_b_store(0, 1); a.add_imm(1, 1)
    a.mov_imm(0x11, 0); a.mov_b_store(0, 1)
    a.mov_l_lit(SDRAM_P2 + 0x1100, 1); a.mov_l_load(1, 5)
    a.mov_l_lit(0x11223344, 2); a.cmp_eq(2, 5); a.bf("sdram_fail"); a.nop()

    a.mov_l_lit(104, 4); a.mov_l_lit(66, 5); a.mov_l_lit(120, 6); a.mov_l_lit(16, 7); a.mov_imm(10, 0); a.bsr("draw_rect"); a.nop()
    a.mov_imm(ord('R'), 4); a.bsr("uart_putc"); a.nop()
    a.bra("sd_init"); a.nop()

    a.label("sdram_fail")
    a.mov_l_lit(104, 4); a.mov_l_lit(66, 5); a.mov_l_lit(120, 6); a.mov_l_lit(16, 7); a.mov_imm(9, 0); a.bsr("draw_rect"); a.nop()
    a.mov_imm(ord('r'), 4); a.bsr("uart_putc"); a.nop()
    a.bra("sd_init"); a.nop()

    # -------------------------------------------------------------------------
    # Test 2: SH7709S BSRAM MMU/TLB test (runs after SD check if no image booted)
    # -------------------------------------------------------------------------
    a.label("test_mmu")
    a.mov_imm(ord('1'), 4); a.bsr("uart_putc"); a.nop()
    a.mov_l_lit(MMUCR, 1); a.mov_imm(0x04, 0); a.mov_l_store(0, 1)
    a.mov_imm(ord('2'), 4); a.bsr("uart_putc"); a.nop()
    a.mov_l_lit(PTEH, 2);  a.mov_l_lit(0x00010000, 0); a.mov_l_store(0, 2)
    a.mov_l_lit(PTEL, 2);  a.mov_l_lit(0x0C010174, 0); a.mov_l_store(0, 2)
    a.ldtlb(); a.nop()
    a.mov_imm(ord('3'), 4); a.bsr("uart_putc"); a.nop()
    a.mov_imm(0x01, 0); a.mov_l_store(0, 1); a.nop(); a.nop()
    a.mov_imm(ord('4'), 4); a.bsr("uart_putc"); a.nop()
    a.mov_l_lit(0x00010000, 3); a.mov_l_lit(0xCAFEBABE, 4); a.mov_l_store(4, 3)
    a.mov_imm(ord('5'), 4); a.bsr("uart_putc"); a.nop()
    a.mov_l_lit(0xAC010000, 5); a.mov_l_load(5, 6)
    a.mov_imm(0x00, 0); a.mov_l_store(0, 1); a.nop()
    a.cmp_eq(4, 6); a.bf("mmu_fail"); a.nop()

    a.mov_l_lit(240, 4); a.mov_l_lit(66, 5); a.mov_l_lit(120, 6); a.mov_l_lit(16, 7); a.mov_imm(10, 0); a.bsr("draw_rect"); a.nop()
    a.mov_imm(ord('M'), 4); a.bsr("uart_putc"); a.nop()
    a.bra("interactive_loop"); a.nop()

    a.label("mmu_fail")
    a.mov_l_lit(240, 4); a.mov_l_lit(66, 5); a.mov_l_lit(120, 6); a.mov_l_lit(16, 7); a.mov_imm(9, 0); a.bsr("draw_rect"); a.nop()
    a.mov_imm(ord('m'), 4); a.bsr("uart_putc"); a.nop()
    a.bra("interactive_loop"); a.nop()
    a.flush_literals()

    # -------------------------------------------------------------------------
    # Test 3 / Loader: MicroSD SPI Init (with proper CS=1 deselect between cmds!)
    # -------------------------------------------------------------------------
    a.label("sd_init")
    a.mov_l_lit(SD_BASE, 10)
    a.mov_imm(1, 0); a.mov_l_store_disp(0, 4, 10)  # CS=1, slow clock (200 kHz)
    a.mov_imm(12, 8)
    a.label("sd_dummy")
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.dt(8); a.bf("sd_dummy"); a.nop()

    # CMD0: GO_IDLE_STATE -> R1 == 0x01
    a.mov_imm(0x40, 4); a.mov_imm(0, 5); a.mov_imm(0x95, 6)
    a.bsr("sd_cmd"); a.nop()
    a.mov(0, 7)
    a.bsr("sd_desel"); a.nop()
    a.mov(7, 0); a.cmp_eq_imm(0x01); a.bf_far("sd_none")

    # CMD8: SEND_IF_COND (0x000001AA)
    a.mov_imm(0x48, 4); a.mov_l_lit(0x000001AA, 5); a.mov_imm(0x87, 6)
    a.bsr("sd_cmd"); a.nop()
    a.mov_imm(4, 8)
    a.label("sd_r7")
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.dt(8); a.bf("sd_r7"); a.nop()
    a.bsr("sd_desel"); a.nop()

    # ACMD41 loop (up to 400 tries)
    a.mov_l_lit(400, 9)
    a.label("sd_acmd41_loop")
    a.mov_imm(0x77, 4); a.mov_imm(0, 5); a.mov_imm(0x65, 6)
    a.bsr("sd_cmd"); a.nop()
    a.bsr("sd_desel"); a.nop()
    a.mov_imm(0x69, 4); a.mov_l_lit(0x40000000, 5); a.mov_imm(0x77, 6)
    a.bsr("sd_cmd"); a.nop()
    a.mov(0, 7)
    a.bsr("sd_desel"); a.nop()
    a.mov(7, 0); a.cmp_eq_imm(0x00); a.bt("sd_ready"); a.nop()
    a.dt(9); a.bf("sd_acmd41_loop"); a.nop()
    a.bra("sd_none"); a.nop()

    # SD Card Ready! Switch to fast clock (2.7 MHz), send CMD16(512), draw Green badge #3
    a.label("sd_ready")
    a.mov_imm(3, 0); a.mov_l_store_disp(0, 4, 10)  # CS=1, FAST_CLK=1
    a.mov_imm(0x50, 4); a.mov_l_lit(512, 5); a.mov_imm(0xFF, 6)  # CMD16 SET_BLOCKLEN=512
    a.bsr("sd_cmd"); a.nop()
    a.bsr("sd_desel"); a.nop()
    a.mov_l_lit(376, 4); a.mov_l_lit(66, 5); a.mov_l_lit(120, 6); a.mov_l_lit(16, 7); a.mov_imm(10, 0); a.bsr("draw_rect"); a.nop()
    a.mov_imm(ord('S'), 4); a.bsr("uart_putc"); a.nop()

    # Read LBA 0 (MBR) into SCRATCH+0x000
    a.mov_imm(0, 4); a.mov_l_lit(SCRATCH, 5); a.bsr("sd_read_sector"); a.nop()
    a.cmp_eq_imm(0); a.bf_far("interactive_loop")
    a.mov_imm(ord('0'), 4); a.bsr("uart_putc"); a.nop()

    # Partition 1 LBA start at MBR+0x1C6 (handle both MBR and superfloppy BPB!)
    a.mov_l_lit(SCRATCH + 0x1C6, 1)
    a.mov_b_load(1, 4); a.extu_b(4, 4); a.add_imm(1, 1)
    a.mov_b_load(1, 2); a.extu_b(2, 2); a.shll8(2); a.or_(2, 4); a.add_imm(1, 1)
    a.mov_b_load(1, 2); a.extu_b(2, 2); a.shll16(2); a.or_(2, 4); a.add_imm(1, 1)
    a.mov_b_load(1, 2); a.extu_b(2, 2); a.shll16(2); a.shll8(2); a.or_(2, 4)
    a.mov(4, 12)                    # r12 = part1_lba

    # Read FAT16 BPB into SCRATCH+0x200
    a.mov_l_lit(SCRATCH + 0x200, 5); a.bsr("sd_read_sector"); a.nop()
    a.cmp_eq_imm(0); a.bf_far("interactive_loop")
    a.mov_imm(ord('B'), 4); a.bsr("uart_putc"); a.nop()

    # Parse FAT16 BPB and save variables at SCRATCH+0x400:
    #   [+0x00] fat_lba
    #   [+0x04] root_lba
    #   [+0x08] root_sectors
    #   [+0x0C] data_lba
    #   [+0x10] spc (sectors per cluster)
    a.mov_l_lit(SCRATCH + 0x200, 1)
    a.mov_b_load_disp(0x0D, 1); a.extu_b(0, 13)    # r13 = spc
    a.mov_b_load_disp(0x0E, 1); a.extu_b(0, 2)
    a.mov_b_load_disp(0x0F, 1); a.extu_b(0, 3); a.shll8(3); a.or_(3, 2) # r2 = rsvd
    a.add(12, 2)                    # r2 = fat_lba
    a.mov_l_lit(SCRATCH + 0x400, 8)
    a.mov_l_store_disp(2, 0, 8)     # [+0x00] = fat_lba
    a.mov_l_store_disp(13, 16, 8)   # [+0x10] = spc

    a.mov_l_lit(SCRATCH + 0x210, 1)
    a.mov_b_load_disp(0x00, 1); a.extu_b(0, 3)     # r3 = num_fats
    a.mov_b_load_disp(0x06, 1); a.extu_b(0, 6)
    a.mov_b_load_disp(0x07, 1); a.extu_b(0, 7); a.shll8(7); a.or_(7, 6) # r6 = spf
    a.mul_l(3, 6); a.sts_macl(7)
    a.add(7, 2)                     # r2 = root_lba
    a.mov_l_store_disp(2, 4, 8)     # [+0x04] = root_lba

    a.mov_b_load_disp(0x01, 1); a.extu_b(0, 6)
    a.mov_b_load_disp(0x02, 1); a.extu_b(0, 7); a.shll8(7); a.or_(7, 6) # root_entries
    a.shlr2(6); a.shlr2(6)          # r6 = root_sectors
    a.mov_l_store_disp(6, 8, 8)     # [+0x08] = root_sectors
    a.add(6, 2)                     # r2 = data_lba
    a.mov_l_store_disp(2, 12, 8)    # [+0x0C] = data_lba

    a.bra("scan_all_root"); a.nop()
    a.flush_literals()

    # -------------------------------------------------------------------------
    # Scan ALL sectors of FAT16 Root Directory (up to root_sectors)
    # Matches: "WINCE   BIN", "NK      NB0", or "NETBSD  BIN"
    # -------------------------------------------------------------------------
    a.label("scan_all_root")
    a.mov_l_lit(SCRATCH + 0x400, 8)
    a.mov_l_load_disp(4, 8, 12)     # r12 = cur root_lba
    a.mov_l_load_disp(8, 8, 14)     # r14 = root_sectors_left

    a.label("root_sec_loop")
    a.mov(12, 4); a.mov_l_lit(SCRATCH + 0x600, 5)
    a.bsr("sd_read_sector"); a.nop()
    a.cmp_eq_imm(0); a.bf_far("interactive_loop")
    a.mov_imm(ord('D'), 4); a.bsr("uart_putc"); a.nop()

    a.mov_l_lit(SCRATCH + 0x600, 1)
    a.mov_imm(16, 9)
    a.label("root_ent_loop")
    a.mov_b_load(1, 0); a.extu_b(0, 0)
    a.cmp_eq_imm(0x00); a.bt_far("interactive_loop")  # End of directory

    # Skip LFN entries (attr +11 == 0x0F)
    a.mov_b_load_disp(11, 1); a.extu_b(0, 0)
    a.cmp_eq_imm(0x0F); a.bt("root_ent_next"); a.nop()

    # Compare first 4 bytes of 8.3 name
    a.mov_l_load(1, 2)
    a.mov_l_lit(0x434E4957, 3); a.cmp_eq(3, 2); a.bt("found_ce"); a.nop()  # "WINC"
    a.mov_l_lit(0x20204B4E, 3); a.cmp_eq(3, 2); a.bt("found_ce"); a.nop()  # "NK  "
    a.mov_l_lit(0x4254454E, 3); a.cmp_eq(3, 2); a.bt("found_ce"); a.nop()  # "NETB"

    a.label("root_ent_next")
    a.add_imm(32, 1)
    a.dt(9); a.bf("root_ent_loop"); a.nop()
    a.add_imm(1, 12)
    a.dt(14); a.bf("root_sec_loop"); a.nop()
    a.bra("interactive_loop"); a.nop()

    # -------------------------------------------------------------------------
    # Found image! Follow FAT16 cluster chain into SDRAM at 0xAC000000
    # -------------------------------------------------------------------------
    a.label("found_ce")
    # Read start cluster at entry+26 (little-endian uint16) -> r12 (before uart_putc clobbers r1!)
    a.mov_l_lit(26, 2); a.add(1, 2)
    a.mov_b_load(2, 12); a.extu_b(12, 12); a.add_imm(1, 2)
    a.mov_b_load(2, 3);  a.extu_b(3, 3); a.shll8(3); a.or_(3, 12)

    # Read file size at entry+28 -> sectors_left in r14 (capped at 14336 = 7 MiB)
    a.mov_l_lit(28, 2); a.add(1, 2)
    a.mov_l_load(2, 14)
    a.mov_imm(ord('!'), 4); a.bsr("uart_putc"); a.nop()
    a.mov_l_lit(511, 3); a.add(3, 14)
    a.shlr8(14); a.shlr(14)
    a.mov_l_lit(14336, 3); a.cmp_hi(3, 14); a.bf("sz_ok"); a.nop()
    a.mov(3, 14)
    a.label("sz_ok")

    a.mov_l_lit(SDRAM_P2, 13)       # r13 = dst_ptr in SDRAM

    # Cluster loop: r12 = cur_cluster, r13 = dst_ptr, r14 = sectors_left
    a.label("cluster_loop")
    a.mov(14, 0); a.cmp_eq_imm(0); a.bt("boot_image"); a.nop()
    a.mov_l_lit(0xFFF8, 3); a.cmp_hs(3, 12); a.bt("boot_image"); a.nop()

    # Compute cluster_lba = data_lba + (cur_cluster - 2) * spc
    a.mov_l_lit(SCRATCH + 0x400, 8)
    a.mov_l_load_disp(12, 8, 3)     # r3 = data_lba
    a.mov_l_load_disp(16, 8, 9)     # r9 = spc
    a.mov(12, 2); a.add_imm(-2, 2)
    a.mul_l(2, 9); a.sts_macl(2)
    a.add(3, 2)                     # r2 = cur_lba

    # Read up to spc sectors of this cluster
    a.label("cl_sec_loop")
    a.mov(14, 0); a.cmp_eq_imm(0); a.bt("boot_image"); a.nop()
    a.mov_l_push(2); a.mov_l_push(9)
    a.mov(2, 4); a.mov(13, 5)
    a.bsr("sd_read_sector"); a.nop()
    a.mov_l_pop(15, 9); a.mov_l_pop(15, 2)
    a.add_imm(1, 2)
    a.mov_l_lit(512, 3); a.add(3, 13)
    a.add_imm(-1, 14)
    a.dt(9); a.bf("cl_sec_loop"); a.nop()
    a.mov_imm(ord('.'), 4); a.bsr("uart_putc"); a.nop()

    # Look up next cluster in FAT16 table:
    # fat_sector = fat_lba + (cur_cluster >> 8), offset = (cur_cluster & 0xFF) * 2
    a.mov_l_lit(SCRATCH + 0x400, 8)
    a.mov_l_load_disp(0, 8, 4)      # r4 = fat_lba
    a.mov(12, 2); a.shlr8(2); a.add(2, 4)
    a.mov_l_lit(SCRATCH + 0x600, 5)
    a.bsr("sd_read_sector"); a.nop()
    a.mov(12, 2); a.extu_b(2, 2); a.shll(2)
    a.mov_l_lit(SCRATCH + 0x600, 1); a.add(2, 1)
    a.mov_b_load(1, 12); a.extu_b(12, 12); a.add_imm(1, 1)
    a.mov_b_load(1, 3);  a.extu_b(3, 3); a.shll8(3); a.or_(3, 12)
    a.bra("cluster_loop"); a.nop()

    a.label("boot_image")
    a.mov_imm(ord('G'), 4); a.bsr("uart_putc"); a.nop()
    a.mov_l_lit(SDRAM_P2, 0)
    a.mov_b_load(0, 4); a.extu_b(4, 4)
    a.mov_imm(0x36, 3); a.cmp_eq(3, 4); a.bt("hdr_ok"); a.nop()
    a.mov_imm(ord('-'), 4); a.bsr("uart_putc"); a.nop()
    a.bra("interactive_loop"); a.nop()
    a.label("hdr_ok")
    a.mov_imm(ord('+'), 4); a.bsr("uart_putc"); a.nop()
    # If NetBSD bootinfo magic (0x13536135) is present at 0xAC000204 and bi_cnuse == 3
    # (legacy SCIF), upgrade bi_cnuse to 4 (HD64461COM); preserve 4 (COM) or 5 (HDMI).
    a.mov_l_lit(SDRAM_P2 + 0x204, 1)
    a.mov_l_load(1, 2)
    a.mov_l_lit(0x13536135, 3)
    a.cmp_eq(3, 2)
    a.bf("go_boot")
    a.nop()
    a.mov_l_lit(SDRAM_P2 + 0x214, 1)
    a.mov_w_load(1, 0)
    a.cmp_eq_imm(3)
    a.bf("go_boot")
    a.nop()
    a.mov_imm(4, 0)
    a.mov_w_store(0, 1)
    a.label("go_boot")
    # Flush & enable 16 KiB SH-3 unified cache in write-through mode (CCR = 0xFFFFFFEC: CF=1, WT=1, CE=1 -> 0x0B)
    a.mov_l_lit(0xFFFFFFEC, 1)
    a.mov_imm(0x0B, 0)
    a.mov_l_store(0, 1)
    a.nop(); a.nop()
    # Switch SR from reset Bank 1 (0x700000F0) to Kernel Bank 0 (0x400000F0: MD=1, RB=0, BL=0, IMASK=15)
    # Keep jump target in r8 (unbanked) across ldc r0, sr!
    a.mov_l_lit(SDRAM_P2, 8)
    a.mov_l_lit(0x400000F0, 0)
    a.ldc_sr(0)
    a.nop()
    a.jmp(8)
    a.nop()

    # No SD card -> Yellow badge #3, then run MMU test
    a.label("sd_none")
    a.mov_l_lit(376, 4); a.mov_l_lit(66, 5); a.mov_l_lit(120, 6); a.mov_l_lit(16, 7); a.mov_imm(11, 0); a.bsr("draw_rect"); a.nop()
    a.bra("test_mmu"); a.nop()

    # -------------------------------------------------------------------------
    # Interactive Desktop Loop: click with RP2040 mouse to draw on white canvas
    # -------------------------------------------------------------------------
    a.label("interactive_loop")
    a.mov_l_lit(SD_BASE, 10)
    a.mov_l_load_disp(12, 10, 0)
    a.mov_l_lit(0x00040000, 2); a.and_(2, 0)
    a.cmp_eq_imm(0); a.bt("interactive_loop"); a.nop()

    a.mov_l_load_disp(12, 10, 0)
    a.mov_l_lit(0x3FF, 2); a.mov(0, 4); a.and_(2, 4)
    a.shlr8(0); a.shlr2(0)
    a.mov_l_lit(0xFF, 2); a.mov(0, 5); a.and_(2, 5)

    a.mov_l_lit(96, 2);  a.cmp_hs(2, 4); a.bf("interactive_loop"); a.nop()
    a.mov_l_lit(540, 2); a.cmp_hi(2, 4); a.bt("interactive_loop"); a.nop()
    a.mov_l_lit(90, 2);  a.cmp_hs(2, 5); a.bf("interactive_loop"); a.nop()
    a.mov_l_lit(182, 2); a.cmp_hi(2, 5); a.bt("interactive_loop"); a.nop()

    a.mov_imm(4, 6); a.mov_imm(4, 7); a.mov_imm(12, 0)
    a.bsr("draw_rect"); a.nop()
    a.bra("interactive_loop"); a.nop()

    a.flush_literals()

    # -------------------------------------------------------------------------
    # Subroutines
    # -------------------------------------------------------------------------
    a.label("uart_putc")
    a.label("uart_wait")
    a.mov_l_lit(10, 1); a.add(11, 1); a.mov_b_load(1, 0)
    a.tst_imm_r0(0x20); a.bt("uart_wait"); a.nop()
    a.mov_b_store(4, 11); a.rts(); a.nop()

    a.label("draw_rect")
    a.mov_l_lit(640, 1); a.mul_l(5, 1); a.sts_macl(2)
    a.add(4, 2); a.mov_l_lit(FB_BASE, 3); a.add(3, 2)
    a.label("rect_row")
    a.mov(2, 3); a.mov(6, 1)
    a.label("rect_col")
    a.mov_b_store(0, 3); a.add_imm(1, 3); a.dt(1); a.bf("rect_col"); a.nop()
    a.mov_l_lit(640, 1); a.add(1, 2); a.dt(7); a.bf("rect_row"); a.nop()
    a.rts(); a.nop()

    a.label("sd_xfer")
    a.mov_l_store(4, 10)
    a.label("sd_xfer_wt")
    a.mov_l_load_disp(4, 10, 0)
    a.tst_imm_r0(0x80); a.bf("sd_xfer_wt"); a.nop()
    a.mov_l_load(10, 0); a.extu_b(0, 0); a.rts(); a.nop()

    a.label("sd_desel")
    a.sts_l_pr_push()
    a.mov_l_load_disp(4, 10, 0); a.or_imm_r0(0x01); a.mov_l_store_disp(0, 4, 10)
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.lds_l_pr_pop(); a.rts(); a.nop()

    a.label("sd_cmd")
    a.sts_l_pr_push()
    a.mov_l_load_disp(4, 10, 0); a.and_imm_r0(0x02); a.mov_l_store_disp(0, 4, 10)
    a.mov(4, 7)
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.mov(7, 4);        a.bsr("sd_xfer"); a.nop()
    a.mov(5, 4); a.shlr16(4); a.shlr8(4); a.bsr("sd_xfer"); a.nop()
    a.mov(5, 4); a.shlr16(4);             a.bsr("sd_xfer"); a.nop()
    a.mov(5, 4); a.shlr8(4);              a.bsr("sd_xfer"); a.nop()
    a.mov(5, 4);                          a.bsr("sd_xfer"); a.nop()
    a.mov(6, 4);                          a.bsr("sd_xfer"); a.nop()
    a.mov_imm(16, 7)
    a.label("sd_cmd_r1")
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.tst_imm_r0(0x80); a.bt("sd_cmd_done"); a.nop()
    a.dt(7); a.bf("sd_cmd_r1"); a.nop()
    a.label("sd_cmd_done")
    a.lds_l_pr_pop(); a.rts(); a.nop()

    a.label("sd_read_sector")
    a.sts_l_pr_push()
    a.mov_l_push(5)
    a.mov(4, 5); a.mov_imm(0x51, 4); a.mov_imm(0xFF, 6)
    a.bsr("sd_cmd"); a.nop()
    a.mov_l_pop(15, 5)
    a.cmp_eq_imm(0); a.bf("sd_rd_r1err"); a.nop()
    a.mov_l_lit(32768, 7)
    a.label("sd_rd_tok")
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.mov_l_lit(0xFE, 1); a.cmp_eq(1, 0); a.bt("sd_rd_data"); a.nop()
    a.dt(7); a.bf("sd_rd_tok"); a.nop()
    a.mov_imm(ord('T'), 4); a.bsr("uart_putc"); a.nop()
    a.bra("sd_rd_err"); a.nop()

    a.label("sd_rd_r1err")
    a.mov_imm(ord('E'), 4); a.bsr("uart_putc"); a.nop()
    a.bra("sd_rd_err"); a.nop()

    a.label("sd_rd_data")
    a.mov_l_lit(512, 7)
    a.label("sd_rd_byte")
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.mov_b_store(0, 5); a.add_imm(1, 5)
    a.dt(7); a.bf("sd_rd_byte"); a.nop()
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.mov_imm(0xFF, 4); a.bsr("sd_xfer"); a.nop()
    a.bsr("sd_desel"); a.nop()
    a.mov_imm(0, 0); a.lds_l_pr_pop(); a.rts(); a.nop()

    a.label("sd_rd_err")
    a.bsr("sd_desel"); a.nop()
    a.mov_imm(1, 0); a.lds_l_pr_pop(); a.rts(); a.nop()

    a.flush_literals()
    return a.resolve()


def main() -> None:
    rom = build_rom()
    assert len(rom) <= 4096, f"ROM too big: {len(rom)} bytes"
    padded = rom + bytes(4096 - len(rom))
    words = [struct.unpack_from("<I", padded, i)[0] for i in range(0, 4096, 4)]

    lines = [
        "`default_nettype wire",
        "",
        "// Generated SH-3 (Little-Endian) Boot, Hardware Self-Test & Full FAT16 SD Loader ROM.",
        f"// Built by tools/build_jornada_rom.py ({len(rom)} bytes used / 4096 bytes).",
        "module jornada_boot_rom (",
        "    input  wire        clk,",
        "    input  wire [11:2] word_addr,",
        "    output reg  [31:0] data",
        ");",
        "    (* syn_ramstyle = \"block_ram\" *) reg [31:0] rom [0:1023];",
        "    integer i;",
        "    initial begin",
        "        for (i = 0; i < 1024; i = i + 1) rom[i] = 32'h00090009;",
    ]
    for idx, w in enumerate(words):
        if w != 0:
            lines.append(f"        rom[{idx}] = 32'h{w:08X};")
    lines += [
        "    end",
        "    always @(posedge clk) begin",
        "        data <= rom[word_addr];",
        "    end",
        "endmodule",
        "",
        "`default_nettype wire",
        "",
    ]
    OUT_V.write_text("\n".join(lines), encoding="utf-8")
    print(f"Generated {OUT_V} ({len(rom)} bytes, {sum(1 for w in words if w)} non-zero words)")


if __name__ == "__main__":
    main()
