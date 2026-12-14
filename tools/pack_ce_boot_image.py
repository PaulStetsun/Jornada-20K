#!/usr/bin/env python3
"""Pack an MSBIN NK.BIN after a small CEBOOT manifest sector.

Disk layout:
  LBA 0: 512-byte JCEBOOT1 manifest
  LBA 1+: byte-exact Windows CE B000FF/MSBIN file, zero-padded to a sector

This is a raw image for the onboard Tang Nano 20K microSD slot. Write it
directly to the card with a raw-disk imaging tool; do not copy it as a file
onto a FAT filesystem. It does not program the FPGA.
"""
from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path
from typing import Optional, Sequence

from tools.check_ce_image import ImageFormatError, parse_msbin, validate_ram_window

SECTOR_SIZE = 512
MANIFEST_MAGIC = b"JCEBOOT1"
MANIFEST_VERSION = 1
IMAGE_LBA = 1


def _parse_int(text: str) -> int:
    try:
        return int(text, 0)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(
            f"invalid integer {text!r}; use decimal or 0x-prefixed hexadecimal"
        ) from exc


def build_manifest_sector(file_size: int, ram_start: int, ram_size: int) -> bytes:
    if file_size <= 0 or file_size > 0xFFFFFFFF:
        raise ImageFormatError("MSBIN file size must fit in a non-zero 32-bit value")
    if ram_start < 0 or ram_start > 0xFFFFFFFF:
        raise ImageFormatError("RAM start must be a 32-bit address")
    if ram_size <= 0 or ram_size > 0xFFFFFFFF or ram_start + ram_size > 0xFFFFFFFF:
        raise ImageFormatError("RAM window is empty or exceeds the 32-bit address space")

    sector = bytearray(SECTOR_SIZE)
    struct.pack_into(
        "<8sIIIII",
        sector,
        0,
        MANIFEST_MAGIC,
        MANIFEST_VERSION,
        IMAGE_LBA,
        file_size,
        ram_start,
        ram_size,
    )
    checksum = sum(sector[:28]) & 0xFFFFFFFF
    struct.pack_into("<I", sector, 28, checksum)
    return bytes(sector)


def build_boot_image(msbin: bytes, ram_start: int, ram_size: int) -> bytes:
    info = parse_msbin(msbin, require_header=True)
    validate_ram_window(info, ram_start, ram_size)
    manifest = build_manifest_sector(len(msbin), ram_start, ram_size)

    padded_size = ((len(msbin) + SECTOR_SIZE - 1) // SECTOR_SIZE) * SECTOR_SIZE
    padded_image = msbin + (b"\x00" * (padded_size - len(msbin)))
    return manifest + padded_image


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Create a raw microSD card image containing one CE NK.BIN."
    )
    parser.add_argument("input", type=Path, help="Windows CE B000FF/MSBIN NK.BIN")
    parser.add_argument("output", type=Path, help="output raw .img file")
    parser.add_argument("--ram-start", required=True, type=_parse_int,
                        help="BSP loadable RAM base address")
    parser.add_argument("--ram-size", required=True, type=_parse_int,
                        help="BSP loadable RAM size in bytes")
    args = parser.parse_args(argv)

    try:
        msbin = args.input.read_bytes()
        image = build_boot_image(msbin, args.ram_start, args.ram_size)
        args.output.write_bytes(image)
        sector_count = len(image) // SECTOR_SIZE
        print("PASS: CEBOOT raw disk image created")
        print(f"Output:          {args.output}")
        print(f"Image size:      {len(image)} bytes ({sector_count} sectors)")
        print(f"Manifest LBA:    0")
        print(f"NK.BIN LBA:      {IMAGE_LBA}")
        print(f"NK.BIN size:     {len(msbin)} bytes (exact length stored in manifest)")
        print(f"RAM window:      0x{args.ram_start:08X} + 0x{args.ram_size:X}")
        print("NOTE: write this image directly to the onboard microSD as a raw disk image; "
              "do not copy it onto a filesystem. This does not make the FPGA boot CE by itself.")
        return 0
    except (OSError, ImageFormatError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
