#!/usr/bin/env python3
"""Static consistency checks for the Tang Nano 20K Gowin project.

Run from the repository root:
    python3 tools/check_gowin_project.py

This is a preflight check, not a replacement for Gowin synthesis or P&R.
It catches manifest/device/top/constraint mistakes before launching Gowin.
"""
from __future__ import annotations

import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "Jornada_20K.gprj"
BUILD = ROOT / "build.tcl"
PROCESS_CONFIG = ROOT / "impl" / "Jornada_20K_process_config.json"

EXPECTED_DEVICE = "GW2AR-18C"
EXPECTED_PART = "GW2AR-LV18QN88C8/I7"
EXPECTED_TOP = "jornada_sh7709s_top"
LEGACY_BRINGUP_TOP = "rtl/jornada_bringup_top.v"

# Snapshot of the package-pin assignments in the author's Next186
# Tang Nano 20K reference CST. Treat these as a compatibility contract:
# shared cables/Companion/SD/UART/audio wiring must not silently move.
EXPECTED_NEXT186_PIN_MAP = {
    "clk27M": "4",
    "BTN[0]": "88", "BTN[1]": "87",
    "spi_pup[0]": "80", "spi_pup[1]": "85",
    "usart_tx": "69", "usart_rx": "70",
    "ps2_kb_clk": "27", "ps2_kb_dat": "28",
    "sigma_l": "29", "sigma_r": "30",
    "tmds_clk_p": "33,34",
    "tmds_d_p[0]": "35,36",
    "tmds_d_p[1]": "37,38",
    "tmds_d_p[2]": "39,40",
    "spi_clk": "83", "spi_mosi": "82", "spi_miso": "84", "mmc_ncs": "81",
    "LED[5]": "20", "LED[4]": "19", "LED[3]": "18",
    "LED[2]": "17", "LED[1]": "16", "LED[0]": "15",
    "mcu_spi_csn": "56", "mcu_spi_sck": "54",
    "mcu_spi_mosi": "41", "mcu_spi_miso": "42", "mcu_spi_irq": "51",
}

REQUIRED_FILES = {
    "rtl/jornada_sh7709s_top.sv",
    "rtl/boot/jornada_boot_rom.v",
    "rtl/memory/jornada_sh7709s_sdram_clock.v",
    "rtl/memory/jornada_sh7709s_sdram_pins.v",
    "rtl/input/jornada_ps2_keyboard.v",
    "rtl/input/jornada_companion_keyboard.v",
    "rtl/input/jornada_companion_mouse.v",
    "rtl/input/jornada_mouse_touch.v",
    "rtl/input/jornada_pen_video_cdc.v",
    "rtl/cpu/hs3/peri/sh7709s_adc.sv",
    "rtl/cpu/hs3/peri/sh7709s_companion_sdc.sv",
    "rtl/vendor/gowin_sp/gowin_sp_256x8.v",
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
    if not PROCESS_CONFIG.is_file():
        fail(f"missing Gowin GUI process configuration: {PROCESS_CONFIG.relative_to(ROOT)}")

    try:
        process_config = __import__("json").loads(PROCESS_CONFIG.read_text(encoding="utf-8"))
    except (ValueError, OSError) as exc:
        fail(f"invalid Gowin process configuration: {exc}")
    if process_config.get("Verilog_Standard") != "Vlg_Std_Sysv2017":
        fail("Gowin GUI process configuration must select SystemVerilog 2017")
    if process_config.get("TopModule") != EXPECTED_TOP:
        fail(f"Gowin GUI process configuration must select top module {EXPECTED_TOP}")
    if process_config.get("OUTPUT_BASE_NAME") != "Jornada_20K":
        fail("Gowin GUI process configuration has the wrong output base name")

    try:
        project_xml = ET.parse(PROJECT)
    except ET.ParseError as exc:
        fail(f"invalid XML in Jornada_20K.gprj: {exc}")

    project = project_xml.getroot()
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

    if LEGACY_BRINGUP_TOP in entries:
        fail(
            f"legacy alternate top {LEGACY_BRINGUP_TOP} is still enabled; "
            f"the only board top must be {EXPECTED_TOP}"
        )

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
    if "set_option -verilog_std sysv2017" not in build_text:
        fail("build.tcl does not enable SystemVerilog 2017")

    top_text = (ROOT / "rtl/jornada_sh7709s_top.sv").read_text(encoding="utf-8")
    if not re.search(rf"\bmodule\s+{re.escape(EXPECTED_TOP)}\b", top_text):
        fail(f"top module declaration not found: {EXPECTED_TOP}")

    # Every top-level signal named in the CST must be a real port of the top.
    constraint_text = (ROOT / "constraints/Jornada_20K.cst").read_text(encoding="utf-8")
    constrained = set(re.findall(r'"([A-Za-z_]\w*)(?:\[[^]]+\])?"', constraint_text))
    declared_ports = set(
        re.findall(
            r"\b(?:input|output|inout)\s+(?:wire|logic)?\s*"
            r"(?:\[[^]]+\]\s*)?([A-Za-z_]\w*)",
            top_text,
        )
    )
    unknown_ports = sorted(constrained - declared_ports)
    if unknown_ports:
        fail("CST references signals not declared as top-level ports: " + ", ".join(unknown_ports))

    # Parse IO_LOC statements and compare the complete shared-board pinout.
    actual_pin_map = {
        name: re.sub(r"\s+", "", location)
        for name, location in re.findall(
            r'\bIO_LOC\s+"([^"]+)"\s+([^;]+);', constraint_text
        )
    }
    missing_locations = sorted(set(EXPECTED_NEXT186_PIN_MAP) - set(actual_pin_map))
    moved_locations = sorted(
        f"{name}: expected {expected}, found {actual_pin_map.get(name, '<missing>')}"
        for name, expected in EXPECTED_NEXT186_PIN_MAP.items()
        if actual_pin_map.get(name) != expected
    )
    missing_ports = sorted(
        {name.split("[", 1)[0] for name in EXPECTED_NEXT186_PIN_MAP} - declared_ports
    )
    if missing_locations:
        fail("Next186-compatible IO_LOC entries missing: " + ", ".join(missing_locations))
    if moved_locations:
        fail("Next186 physical pinout mismatch: " + "; ".join(moved_locations))
    if missing_ports:
        fail("Next186-compatible top-level ports missing: " + ", ".join(missing_ports))

    print(
        "PASS: Gowin project preflight "
        f"({len(entries)} enabled files, {len(hs3_rtl)} HS3 SystemVerilog files, "
        f"{EXPECTED_PART}, top={EXPECTED_TOP}, SystemVerilog 2017, "
        f"{len(constrained)} constrained port names). "
    )
    print("NOTE: synthesis, place-and-route, timing closure and board operation still require Gowin EDA and hardware.")


if __name__ == "__main__":
    main()
