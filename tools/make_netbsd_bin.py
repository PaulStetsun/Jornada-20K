#!/usr/bin/env python3
"""
Converts NetBSD 11.1/hpcsh ELF kernel (sd_files/netbsd.elf) into a flat
bootable SH-3 image (sd_files/NETBSD_BOOT.BIN -> D:\WINCE.BIN) with:
  - SH-3 trampoline at 0xAC000000 (starts with byte 0x36 to pass Boot ROM hdr check)
  - struct bootinfo at 0x8C000200 configured for HP Jornada 620LX (SH7709 + HD64461,
    640x240 8bpp framebuffer at 0xB2000000, builtin LCD + 115200 serial console)
  - Full NetBSD 11.1/hpcsh LOAD segments placed at their exact P1 offsets
  - Zeroes BSS and jumps to ELF entry point 0x8C001000 with (argc, argv, &bootinfo)
"""
from __future__ import annotations
import struct, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_jornada_rom import SH3Asm

ROOT = Path(__file__).resolve().parents[1]
ELF_PATH = ROOT / "sd_files" / "netbsd.elf"
OUT_PATH = ROOT / "sd_files" / "NETBSD_BOOT.BIN"

BASE_VADDR = 0x8C000000


def build_trampoline(entry_va: int, bss_start_va: int, bss_end_va: int) -> bytes:
    a = SH3Asm(0xAC000000)

    # First instruction MUST have low byte 0x36 (0xDB36 = mov.l @(0x36*4, PC), r11)
    # so the existing Jornada-20K Boot ROM header check passes without reflashing!
    # 0xAC000000 + 4 + 0x36*4 = 0xAC0000DC -> place HD_UART (0xB0008000) at offset 0xDC.
    a.emit16(0xDB36)                # mov.l @(0xDC), r11  (r11 = 0xB0008000)

    # Print "NBSD\r\n" on UART
    for ch in b"NBSD\r\n":
        a.mov_imm(ch, 4)
        a.bsr("uart_putc")
        a.nop()

    # Zero BSS (using uncached P2 address: bss_start_va | 0x20000000)
    a.mov_l_lit(bss_start_va | 0x20000000, 1)
    a.mov_l_lit(bss_end_va   | 0x20000000, 2)
    a.mov_imm(0, 0)
    a.label("zero_bss")
    a.cmp_hs(2, 1)                  # T=1 if r1 >= r2
    a.bt("bss_done")
    a.nop()
    a.mov_l_store(0, 1)
    a.add_imm(4, 1)
    a.bra("zero_bss")
    a.nop()

    a.label("bss_done")
    # Set up NetBSD/hpcsh machine_startup(argc, argv, bootinfo)
    a.mov_l_lit(0x8C000FF0, 15)     # SP right below kernel text (0x8C001000)
    a.mov_imm(2, 4)                 # r4 = argc = 2 ("netbsd", "-v")
    a.mov_l_lit(0x8C000300, 5)      # r5 = argv
    a.mov_l_lit(0x8C000200, 6)      # r6 = &bootinfo
    a.mov_l_lit(entry_va, 0)        # r0 = 0x8C001000
    a.jmp(0)
    a.nop()

    a.label("uart_putc")
    a.label("uart_wait")
    a.mov_imm(10, 1); a.add(11, 1); a.mov_b_load(1, 0)
    a.tst_imm_r0(0x20); a.bt("uart_wait"); a.nop()
    a.mov_b_store(4, 11); a.rts(); a.nop()

    a.flush_literals()
    raw = bytearray(a.resolve())
    assert len(raw) <= 0xDC, f"Trampoline too large ({len(raw)} > 0xDC)"
    raw += bytes(0xDC - len(raw))
    raw += struct.pack("<I", 0xB0008000)  # literal at 0xDC for 0xDB36
    return bytes(raw)


def build_bootinfo(cnuse: int = 4) -> bytes:
    # struct bootinfo (36 bytes, SH-3 LE):
    #   short length (36), short reserved (0), int magic (0x13536135),
    #   void *fb_addr (0xB2000000),
    #   short fb_line_bytes (640), short fb_width (640), short fb_height (240), short fb_type (3 = D8_00),
    #   short bi_cnuse (4 = BI_CNUSE_HD64461COM, 5 = BI_CNUSE_HD64461VIDEO), short pad (0),
    #   ulong platid_cpu (0x08104000 = SH_3_7709),
    #   ulong platid_machine (0x02C10100 = HP_LX_620 / Jornada 620LX),
    #   long timezone (0)
    return struct.pack(
        "<HHI I HHHH HH I I i",
        36, 0, 0x13536135,
        0xB2000000,
        640, 640, 360, 3,
        cnuse, 0,
        0x08104000,
        0x02C10100,
        0,
    )


def main() -> None:
    elf_path = Path(sys.argv[1]) if len(sys.argv) > 1 else ELF_PATH
    out_path = Path(sys.argv[2]) if len(sys.argv) > 2 else OUT_PATH
    cnuse = int(sys.argv[3]) if len(sys.argv) > 3 else 4
    elf = elf_path.read_bytes()
    _, _, _, _, e_entry, e_phoff, _, _, _, e_phentsize, e_phnum = struct.unpack_from("<16sHHIIIIIHHH", elf, 0)

    max_file_end = 0
    bss_start = 0
    bss_end = 0
    segs = []
    for i in range(e_phnum):
        p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_flags, p_align = struct.unpack_from(
            "<IIIIIIII", elf, e_phoff + i * e_phentsize
        )
        if p_type == 1:
            off_in_img = p_vaddr - BASE_VADDR
            segs.append((off_in_img, p_offset, p_filesz, p_memsz))
            if off_in_img + p_filesz > max_file_end:
                max_file_end = off_in_img + p_filesz
            if p_memsz > p_filesz:
                bss_start = p_vaddr + p_filesz
                bss_end = p_vaddr + p_memsz

    # Align BSS bounds to 4 bytes
    bss_start &= ~3
    bss_end = (bss_end + 3) & ~3

    # Build flat image (up to max_file_end, rounded up to 512B sector)
    img_len = (max_file_end + 511) & ~511
    img = bytearray(img_len)

    # Copy ELF LOAD segments (skipping first 0x1000 header space so our trampoline + bootinfo live there)
    for off_in_img, p_offset, p_filesz, _ in segs:
        start = 0x1000 if off_in_img == 0 else off_in_img
        delta = start - off_in_img
        img[start : off_in_img + p_filesz] = elf[p_offset + delta : p_offset + p_filesz]

    # Place trampoline at 0x0000
    tramp = build_trampoline(e_entry, bss_start, bss_end)
    img[0 : len(tramp)] = tramp

    # Place struct bootinfo at 0x0200
    bi = build_bootinfo(cnuse)
    img[0x200 : 0x200 + len(bi)] = bi

    # Place argv at 0x0300: argv[0] = 0x8C000310 ("netbsd"), argv[1] = 0x8C000318 ("v"), argv[2] = NULL
    struct.pack_into("<III", img, 0x300, 0x8C000310, 0x8C000318, 0)
    img[0x310 : 0x317] = b"netbsd\x00"
    img[0x318 : 0x31A] = b"v\x00"

    out_path.write_bytes(img)
    print(f"Built {out_path}: {len(img)} bytes ({len(img)/1024:.1f} KiB, cnuse={cnuse})")
    print(f"  Entry: 0x{e_entry:08X}, BSS: 0x{bss_start:08X}..0x{bss_end:08X}, byte0=0x{img[0]:02X}")


if __name__ == "__main__":
    main()
