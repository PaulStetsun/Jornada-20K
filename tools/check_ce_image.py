#!/usr/bin/env python3
"""Validate a Windows CE MSBIN/B000FF image before loading it on the SH-3 target.

This tool checks the container structure and per-record additive checksums. It
does not prove that an image contains a valid CE ROMHDR/TOC, matches the SH-3
CPU, or has a compatible BSP/OAL.
"""
from __future__ import annotations

import argparse
import json
import struct
import sys
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Optional, Sequence, Tuple

MAGIC = b"B000FF\n"
U32_LIMIT = 1 << 32


class ImageFormatError(ValueError):
    """Raised when an MSBIN container is malformed or inconsistent."""


@dataclass(frozen=True)
class Segment:
    address: int
    length: int
    checksum: int


@dataclass(frozen=True)
class ImageInfo:
    file_size: int
    has_header: bool
    image_start: Optional[int]
    image_span: Optional[int]
    segment_count: int
    total_data_bytes: int
    lowest_address: int
    highest_address_exclusive: int
    entry_point: int
    entry_point_is_in_data: bool
    segments: Tuple[Segment, ...]


def _u32(data: bytes, offset: int) -> int:
    if offset < 0 or offset + 4 > len(data):
        raise ImageFormatError("truncated 32-bit field")
    return struct.unpack_from("<I", data, offset)[0]


def parse_msbin(data: bytes, *, require_header: bool = True) -> ImageInfo:
    """Parse an MSBIN stream, checking all section checksums and boundaries.

    MSBIN fields are little-endian even when the target SH-3 system is
    configured big-endian. Segment payload bytes are left unchanged.
    """
    if not data:
        raise ImageFormatError("empty image")

    has_header = data.startswith(MAGIC)
    if require_header and not has_header:
        raise ImageFormatError('missing "B000FF\\n" Windows CE image signature')

    cursor = 0
    image_start: Optional[int] = None
    image_span: Optional[int] = None
    image_end: Optional[int] = None

    if has_header:
        if len(data) < len(MAGIC) + 8:
            raise ImageFormatError("truncated B000FF image header")
        cursor = len(MAGIC)
        image_start = _u32(data, cursor)
        image_span = _u32(data, cursor + 4)
        cursor += 8
        if image_span == 0:
            raise ImageFormatError("image header declares a zero-length address span")
        image_end = image_start + image_span
        if image_end > U32_LIMIT:
            raise ImageFormatError("image header address span wraps past 0xFFFFFFFF")

    segments = []
    total_data_bytes = 0
    lowest: Optional[int] = None
    highest: Optional[int] = None
    entry_point: Optional[int] = None

    while cursor < len(data):
        if len(data) - cursor < 12:
            raise ImageFormatError(
                f"truncated record header at file offset 0x{cursor:X}"
            )

        address, length, checksum = struct.unpack_from("<III", data, cursor)
        cursor += 12

        # The mandatory final record has address=0, length=entry point,
        # checksum=0. It must be the very last record in the file.
        if address == 0:
            if checksum != 0:
                raise ImageFormatError("execution record checksum must be zero")
            if cursor != len(data):
                raise ImageFormatError("bytes remain after the execution record")
            entry_point = length
            break

        if length == 0:
            raise ImageFormatError(
                f"zero-length data record at file offset 0x{cursor - 12:X}"
            )
        end = address + length
        if end > U32_LIMIT:
            raise ImageFormatError(
                f"record at 0x{address:08X} wraps past the 32-bit address space"
            )
        if cursor + length > len(data):
            raise ImageFormatError(
                f"record at 0x{address:08X} declares {length} bytes, "
                f"but only {len(data) - cursor} remain"
            )

        payload = data[cursor:cursor + length]
        actual_checksum = sum(payload) & 0xFFFFFFFF
        if actual_checksum != checksum:
            raise ImageFormatError(
                f"checksum mismatch for record 0x{address:08X}: "
                f"stored 0x{checksum:08X}, calculated 0x{actual_checksum:08X}"
            )

        if image_start is not None and image_end is not None:
            if address < image_start or end > image_end:
                raise ImageFormatError(
                    f"record 0x{address:08X}..0x{end - 1:08X} lies outside "
                    f"header span 0x{image_start:08X}..0x{image_end - 1:08X}"
                )

        segments.append(Segment(address, length, checksum))
        total_data_bytes += length
        lowest = address if lowest is None else min(lowest, address)
        highest = end if highest is None else max(highest, end)
        cursor += length

    if entry_point is None:
        raise ImageFormatError("missing final execution-address record")
    if not segments or lowest is None or highest is None:
        raise ImageFormatError("image contains no data records")

    if image_start is not None and image_end is not None:
        if lowest != image_start or highest != image_end:
            raise ImageFormatError(
                "header image span does not match the lowest/highest data records "
                f"(header 0x{image_start:08X}..0x{image_end - 1:08X}, "
                f"records 0x{lowest:08X}..0x{highest - 1:08X})"
            )

    entry_covered = any(
        segment.address <= entry_point < segment.address + segment.length
        for segment in segments
    )
    return ImageInfo(
        file_size=len(data),
        has_header=has_header,
        image_start=image_start,
        image_span=image_span,
        segment_count=len(segments),
        total_data_bytes=total_data_bytes,
        lowest_address=lowest,
        highest_address_exclusive=highest,
        entry_point=entry_point,
        entry_point_is_in_data=entry_covered,
        segments=tuple(segments),
    )


def validate_ram_window(info: ImageInfo, ram_start: int, ram_size: int) -> None:
    """Require every load record and the entry point to fit a chosen RAM map."""
    if ram_start < 0 or ram_start >= U32_LIMIT:
        raise ImageFormatError("RAM start must be a 32-bit address")
    if ram_size <= 0 or ram_start + ram_size > U32_LIMIT:
        raise ImageFormatError("RAM window is empty or exceeds the 32-bit address space")
    ram_end = ram_start + ram_size

    for segment in info.segments:
        segment_end = segment.address + segment.length
        if segment.address < ram_start or segment_end > ram_end:
            raise ImageFormatError(
                f"record 0x{segment.address:08X}..0x{segment_end - 1:08X} "
                f"does not fit RAM window 0x{ram_start:08X}..0x{ram_end - 1:08X}"
            )

    if not (ram_start <= info.entry_point < ram_end):
        raise ImageFormatError(
            f"entry point 0x{info.entry_point:08X} is outside RAM window "
            f"0x{ram_start:08X}..0x{ram_end - 1:08X}"
        )


def _parse_int(text: str) -> int:
    try:
        return int(text, 0)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(
            f"invalid integer {text!r}; use decimal or 0x-prefixed hexadecimal"
        ) from exc


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Check a Windows CE B000FF/MSBIN image and its record checksums."
    )
    parser.add_argument("image", type=Path, help="Windows CE .BIN image")
    parser.add_argument(
        "--allow-headerless",
        action="store_true",
        help="accept an MSBIN stream without the optional B000FF header",
    )
    parser.add_argument(
        "--ram-start",
        type=_parse_int,
        help="first loadable address of the target RAM window (for example 0xAC000000)",
    )
    parser.add_argument(
        "--ram-size",
        type=_parse_int,
        help="size in bytes of the target RAM window (for this board, 0x7F0000)",
    )
    parser.add_argument("--json", action="store_true", help="print machine-readable JSON")
    args = parser.parse_args(argv)

    if (args.ram_start is None) != (args.ram_size is None):
        parser.error("--ram-start and --ram-size must be used together")

    try:
        raw = args.image.read_bytes()
        info = parse_msbin(raw, require_header=not args.allow_headerless)
        if args.ram_start is not None:
            validate_ram_window(info, args.ram_start, args.ram_size)

        result = asdict(info)
        if args.ram_start is not None:
            result["ram_window"] = {
                "start": args.ram_start,
                "size": args.ram_size,
                "end_exclusive": args.ram_start + args.ram_size,
                "validated": True,
            }

        if args.json:
            print(json.dumps(result, indent=2))
        else:
            print("PASS: Windows CE MSBIN container structure and record checksums")
            print(f"File size:       {info.file_size} bytes")
            print(f"Header:          {'B000FF present' if info.has_header else 'headerless'}")
            if info.image_start is not None and info.image_span is not None:
                print(f"Header span:     0x{info.image_start:08X} + 0x{info.image_span:X}")
            print(f"Data records:    {info.segment_count}")
            print(f"Payload bytes:   {info.total_data_bytes}")
            print(
                f"Address range:   0x{info.lowest_address:08X}.."
                f"0x{info.highest_address_exclusive - 1:08X}"
            )
            print(f"Entry point:     0x{info.entry_point:08X}")
            print(
                "Entry in data:   "
                + ("yes" if info.entry_point_is_in_data else "no (review startup mapping)")
            )
            if args.ram_start is not None:
                print(
                    f"RAM window:      0x{args.ram_start:08X}.."
                    f"0x{args.ram_start + args.ram_size - 1:08X} (fits)"
                )
            print(
                "NOTE: container validation does not prove SH-3 compatibility, "
                "a valid CE TOC/ROMHDR, or a matching BSP/OAL."
            )
        return 0
    except (OSError, ImageFormatError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
