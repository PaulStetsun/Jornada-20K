#!/usr/bin/env python3
"""Static consistency checks for the Tang Nano 20K Gowin project.

Run from the repository root:
    python3 tools/check_gowin_project.py

This does not replace Gowin synthesis or place-and-route. It catches missing
files, duplicate manifest entries, and top/device mismatches before launching
the vendor toolchain.
"""
from __future__ import annotations

import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "Jornada_20K.gprj"
BUILD = ROOT / "build.tcl"

EXPECTED_DEVICE = "GW2AR-18C"
EXPECTED_PART = "GW2AR-LV18QN88C8/I7"
EXPECTED_TOP = "jornada_sh7709s_top"

REQUIRED_FILES = {
    "rtl/jornada_sh7709s_top.sv",
    "rtl/boot/jornada_boot_rom.v",
    "rtl/memory/jornada_sh7709s_sdram_clock.v",
    "rtl/memory/jornada_sh7709s_sdram_pins.v",
    "rtl/input/jornada_ps2_keyboard.v",
    "rtl/input/jornada_companion_mouse.v",
    "rtl/input/jornada_mouse_touch.v",
    "rtl/video/jornada_vga_timing.v",
    "rtl/video/jornada_test_pattern.v",
    "constraints/Jornada_20K.cst",
    "constraints/Jornada_20K.sdc",
}


def fail(message: str) -> None:
    print(f"ERROR: {message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> None:
    if not PROJECT.is_file():
        fail(f"missing project file: {PROJECT.relative_to(ROOT)}")
    if not BUILD.is_file():
        fail(f"missing build script: {BUILD.relative_to(ROOT)}")

    try:
        tree = ET.parse(PROJECT)
    except ET.ParseError as exc:
        fail(f"invalid XML in Jornada_20K.gprj: {exc}")

    project = tree.getroot()
    device = project.find("Device")
    if device is None:
        fail("project has no Device element")
    if device.get("name") != EXPECTED_DEVICE:
        fail(f"wrong FPGA family: expected {EXPECTED_DEVICE}, got {device.get('name')}")
    if device.get("pn") != EXPECTED_PART:
        fail(f"wrong FPGA part: expected {EXPECTED_PART}, got {device.get('pn')}")

    file_list = project.find("FileList")
    if file_list is None:
        fail("project has no FileList")

    entries = [
        entry.get("path", "")
        for entry in file_list.findall("File")
        if entry.get("enable", "1") != "0"
    ]
    if not entries:
        fail("project FileList is empty")

    duplicates = sorted({path for path in entries if entries.count(path) > 1})
    if duplicates:
        fail("duplicate project entries: " + ", ".join(duplicates))

    missing = sorted(path for path in entries if not (ROOT / path).is_file())
    if missing:
        fail("manifest references missing files: " + ", ".join(missing))

    absent_required = sorted(REQUIRED_FILES - set(entries))
    if absent_required:
        fail("required files not enabled in project: " + ", ".join(absent_required))

    # Do not silently leave part of the selected HS3 core out of the project.
    hs3_rtl = {
        path.relative_to(ROOT).as_posix()
        for path in (ROOT / "rtl/cpu/hs3").rglob("*.sv")
        if path.is_file()
    }
    missing_hs3 = sorted(hs3_rtl - set(entries))
    if missing_hs3:
        fail("HS3 RTL files missing from project: " + ", ".join(missing_hs3))

    build_text = BUILD.read_text(encoding="utf-8")
    if f"-top_module {EXPECTED_TOP}" not in build_text:
        fail(f"build.tcl does not select top module {EXPECTED_TOP}")
    if "run all" not in build_text:
        fail("build.tcl does not invoke the complete Gowin flow (run all)")

    top_text = (ROOT / "rtl/jornada_sh7709s_top.sv").read_text(encoding="utf-8")
    if f"module {EXPECTED_TOP}" not in top_text:
        fail(f"top module declaration not found: {EXPECTED_TOP}")

    print(
        "PASS: Gowin manifest is consistent "
        f"({len(entries)} enabled files, {len(hs3_rtl)} HS3 SystemVerilog files, "
        f"{EXPECTED_PART}, top={EXPECTED_TOP})."
    )
    print("NOTE: this is a static project check; synthesis and place-and-route still require Gowin EDA.")


if __name__ == "__main__":
    main()
