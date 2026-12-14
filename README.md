# Jornada-20K

FPGA-native SH-3 handheld-computer project for the **Sipeed Tang Nano 20K**. The HP Jornada 620LX / Hitachi SH7709 is a useful peripheral reference, not a requirement to reproduce that exact PDA. The target is a custom compact SH-3 handheld capable of running a suitably built Windows CE image.

The goal is to run Windows CE natively on a custom SH-3 system. This is not a PC emulator or software CPU emulator: the CPU and selected SoC/peripheral logic execute as RTL in the FPGA.

> **Current milestone: integrated SH-3 bring-up platform. Windows CE does not boot yet.** The top combines the HS3 SH-3 core, MMU bridge, native BSC, board SDRAM, HDMI test raster, a Companion HID keyboard-to-matrix adapter, a native onboard microSD SPI host, and direct PS/2 keyboard fallback. The Companion is keyboard-only; it is not used for storage or mouse input. The generated bare-metal ROM validates SDRAM, initializes the microSD card, and loads a validated MSBIN image from raw sectors. CI tests the RTL and software paths; Gowin synthesis, place-and-route, timing closure and physical board operation still need to be checked.

## Hardware target

| Item | HP Jornada 620LX reference | Tang Nano 20K implementation |
|---|---|---|
| CPU | Hitachi SH7709 / SH-3, 75 MHz | HyperSquid3 SH-3 RTL, 64.8 MHz project clock |
| OS | Windows CE 2.0 / Handheld PC generation | Custom CE 2.x BSP/OAL target; not booted yet |
| Display | 640×240 colour LCD | 640×480 HDMI test raster; logical 640×240 area centred |
| RAM | 16 MiB | 8 MiB embedded 32-bit SDR SDRAM; reduced-memory custom target |
| Keyboard | Scanned 8×16 matrix | Companion USB HID or direct PS/2 Set-2 translated to the matrix |
| Pointer | SH7709 ADC touch panel | Not connected in the current keyboard-and-SD bring-up build |
| Companion | HD64461 | RP2040 FPGA Companion is used only as a USB HID keyboard bridge |

The board's 8 MiB SDRAM is the selected design target, not a temporary reason to change CPU architecture. Early Windows CE Handheld PC configurations were announced with base memory as low as 2 MiB, but this does not guarantee that an arbitrary CE image fits. The actual target must be a custom Windows CE 2.x image and BSP/OAL configured for this FPGA memory map. An unmodified Jornada 620LX ROM (a 16 MiB device) must not be assumed to boot. See [the target profile](docs/WINDOWS_CE_TARGET.md).

The Jornada panel ratio is **8:3**, not 16:9. HDMI currently adds vertical space around the 640×240 logical region; it does not change the guest resolution or implement a CE display driver.

## What is implemented

### SH-3 CPU and MMU
- HyperSquid3 SH-3 RTL is included under `rtl/cpu/hs3/`, with its upstream BSD license retained.
- The SH7709S-compatible MMU/TLB path is connected through the CPU's LBus bridge and enabled in the board top.
- CPU regression runs in CI. The MMU translation/protection module has a separate simulation test.
- This does not prove complete SH7709 silicon compatibility or execution of the Jornada firmware.

### BSC and SDRAM
- The native SH7709S BSC drives the Tang Nano 20K embedded 64-Mbit × 32 SDRAM through `rtl/memory/`.
- The selected map is the lower SDRAM area, with the project's BSC AMX/width settings documented in `docs/PLATFORM_620LX.md`.
- The SDRAM clock is phase shifted relative to CKIO using the PLL phase output.
- The generated SH-3 boot ROM configures BSC/refresh/SDRAM mode, writes and reads selected row/bank/top-of-memory signatures, and checks byte/halfword lanes.
- The boot-ROM content, SDRAM pin translation, and phase-clock adapter have standalone CI tests. These tests do **not** substitute for a physical SDRAM read/write/refresh test.

**DQM polarity note:** the SH7709 BSC output named `WE_n[3:0]` is dual-purpose. During ordinary asynchronous bus cycles it represents active-low write strobes; during SDRAM cycles it carries the active-high DQM mask. The SDRAM adapter forwards the SDRAM-cycle value directly to `O_sdram_dqm`; do not add an inverter.

### HDMI video
- HDMI test raster: 640×480 at approximately 60 Hz (25.2 MHz pixel clock).
- The Jornada-shaped 640×240 area is centred in the raster.
- The current image is a test pattern, not a Windows CE desktop or CPU-written framebuffer. The HD64461 LCD controller, framebuffer memory and video DMA/scanout are not implemented yet.

### Keyboard input
Both keyboard sources close the Jornada's native 8×16 matrix. A USB HID keyboard connected to the RP2040 Companion sends make/release events over SPI; the Companion is not used for mouse or disk I/O. A separate direct PS/2 Set-2 keyboard can connect to the FPGA:

| Direct PS/2 signal | Tang Nano 20K package pin |
|---|---:|
| Clock | 27 |
| Data | 28 |

The Companion path maps HID usages to matrix contacts in `jornada_companion_keyboard.v`. The direct PS/2 path receives 11-bit Set-2 frames in `jornada_ps2_keyboard.v`. Both row outputs are combined, so keys from both sources can remain held simultaneously. Common alphanumeric, modifier, function, navigation and keypad keys are mapped; unknown keys are ignored. The direct PS/2 receiver is read-only and does not send host commands or control keyboard LEDs.

The direct PS/2 lines are open-collector and use 3.3 V pull-ups. **Do not connect 5 V logic directly to FPGA pins.**

### Native microSD storage
The onboard Tang Nano 20K microSD socket is the actual boot medium. The RP2040 Companion does not carry sectors and does not need to host a disk image.

- The physical SPI pins match the existing Next186 wiring: `mmc_ncs` pin 81, `spi_clk` pin 83, `spi_mosi` pin 82 and `spi_miso` pin 84. The pull-up controls `spi_pup[1:0]` remain high.
- The SH-3 BSC exposes a byte-wide SPI host at P2 alias `0xA4000200..0xA400020F`: DATA at +0x00, chip-select at +0x04, STATUS at +0x08 and clock divider at +0x0C.
- `rtl/cpu/hs3/peri/sh7709s_spi_sd.sv` performs the physical SPI byte transfers. It uses mode 0, MSB-first framing, a bounded BUSY state and an overrun flag.
- `software/ce_bsp/sh7709_sdc.c` initializes SD v1/v2 and SDHC cards and implements single-sector CMD17 reads and CMD24 writes. The caller repeats the sector operation for multi-sector files.
- The freestanding boot path reads LBA 0 for the `JCEBOOT1` manifest, then streams the MSBIN file from the following sectors. The raw card image is not a FAT file and must be written directly to the microSD as a disk image.
- A CE-facing block-device/FAT driver is not implemented yet. The native host and bootloader sector reader do not by themselves provide Windows CE runtime storage support.

### Windows CE image preflight and packaging

The repository includes a host-side validator for Platform Builder `NK.BIN` / MSBIN files and a raw image packer:

```sh
python3 tools/check_ce_image.py NK.BIN
python3 tools/check_ce_image.py NK.BIN --json
python3 tools/pack_ce_boot_image.py NK.BIN CEBOOT.img \
  --ram-start 0xAC000000 --ram-size 0x7F0000
```

The packer creates a raw image with a `JCEBOOT1` manifest at LBA 0 and the exact Windows CE `NK.BIN` byte stream from LBA 1. The SH-3 bootloader parses the manifest, reads sectors from the onboard microSD controller and streams the MSBIN records into the declared SDRAM window.

The validator checks container structure and per-record checksums; it does not prove that the image contains a usable SH-3 CE kernel, ROMHDR/TOC, or matching BSP/OAL. The packer verifies that the image's load records fit the RAM window you supply. Only use the current Area-3 P2 alias (`0xAC000000`, 8 MiB) when the CE BSP is deliberately configured for that mapping.

**The reset ROM now calls the C loader after SDRAM validation and jumps to the MSBIN entry point if all checks succeed.** Write `CEBOOT.img` directly to the onboard microSD card using a raw-disk imaging tool; do not copy it as a file onto a formatted filesystem. A real Windows CE image/BSP has not yet been supplied or booted, and the FPGA/SDRAM/microSD hardware path still needs Gowin P&R and physical validation.

### RP2040 Companion keyboard wiring

| Signal | FPGA pin |
|---|---:|
| SPI CSn | 56 |
| SPI SCK | 54 |
| SPI MOSI | 41 |
| SPI MISO | 42 |
| SPI IRQ | 51 |
| GND | GND |

Connect the RP2040 Companion to these pins and common GND. Use it for USB HID keyboard input only. Disk I/O uses the onboard microSD socket, not Companion SPI.

## Build in Gowin EDA

Project: `Jornada_20K.gprj`  
GUI process configuration: `impl/Jornada_20K_process_config.json`  
Board top: `jornada_sh7709s_top`  
Device: `GW2AR-LV18QN88C8/I7`

### GUI

1. Open `Jornada_20K.gprj` in Gowin EDA.
2. The accompanying `impl/Jornada_20K_process_config.json` pins the GUI synthesis language to **SystemVerilog 2017**. In **Project → Configuration → Synthesis → General**, verify that **Verilog Standard** reads **SystemVerilog 2017** (not Verilog 2001). If it does not, select SystemVerilog 2017 and save the project settings.
3. In the hierarchy, select `jornada_sh7709s_top` and choose **Set as Top Module** if Gowin did not select it automatically.
4. Confirm the device shown above and that all RTL, CST and SDC files are enabled.
5. Run **Synthesize**, then **Place & Route**, then **Generate Bitstream**.
6. Inspect the synthesis, I/O, PLL, timing and P&R reports. Do not program the board if the flow reports errors or timing failures.

The legacy `jornada_bringup_top.v` source is retained for reference but is deliberately **not** included in the Gowin project, so it cannot be selected as a competing top.

### Command line

From the repository root:

```sh
python3 tools/check_gowin_project.py
gw_sh build.tcl
```

On Windows the shell may be named `gw_sh.exe`. `build.tcl` selects `jornada_sh7709s_top` and invokes Gowin's complete `run all` flow.

The Python check verifies project XML, device/part, required files, all HS3 source files, top selection in the TCL script, top-port names, and the exact shared package-pin map from `Next186-Tang-Nano-20K`. It is only a static preflight check; it does not synthesize the design.

## Simulation and CI

The GitHub Actions workflow is `.github/workflows/rtl-smoke.yml`. The workflow runs on pushes and pull requests; check the repository Actions page for the latest result.

Current automated checks include:
- Companion HID keyboard-to-matrix make/release integration test.
- Native microSD SPI host byte framing, mode-0 timing, status and overrun RTL test.
- Host-model SD card initialization (CMD0/CMD8/ACMD41/CMD58) and SDHC sector read/write protocol test.
- MSBIN loader, CEBOOT manifest and packaging tests.
- SH7709S MMU/TLB translation and protection test.
- SDRAM pin translation and phase-clock tests.
- PS/2 Set-2 receive, parity, make/break, multiple pressed keys, E0 extended-key handling, E1 Pause suppression, and matrix scanning.
- Boot ROM assembly/content test.
- HyperSquid3 CPU-core regression.
- Gowin project manifest preflight and integrated board-top Verilator lint.

These automated tests verify RTL components and elaboration. They do not establish Gowin synthesis success, timing closure, correct electrical operation, or Windows CE compatibility.

## Work still required for Windows CE

1. Validate SDRAM initialization, timing, byte lanes and refresh on the physical board; add a longer retention/address test.
2. Obtain or build a matching Windows CE 2.x SH-3 NK.BIN and complete its board-specific BSP/OAL startup, page-table, exception and interrupt configuration.
3. Build or obtain a valid Windows CE 2.x SH-3 image and implement its board-specific startup/OAL for the 8 MiB memory map, exception vectors, page tables, timers and interrupt routing.
4. Implement the CE-facing display path: framebuffer storage, a minimal LCD/display controller and scanout. The present HDMI output is only a test raster.
5. Finish the CE-facing block-device/FAT driver on top of the native microSD sector API; test sectors, errors, timeouts, card removal and write protection end to end.
6. Add the remaining UART/audio/serial facilities required by the selected CE image. The Next186-compatible physical pins are reserved and currently held at safe idle levels.
7. Run the complete Gowin flow, inspect resource/timing closure, then validate the bitstream and CE boot on physical hardware.

## References and provenance

- [HyperSquid3 SH-3 core](https://github.com/ika-musume/HS3) — imported RTL and retained upstream license.
- [MiSTle FPGA Companion](https://github.com/MiSTle-Dev/FPGA-Companion) — RP2040 USB HID keyboard bridge; not used for disk storage.
- [Linux Jornada 6xx keyboard driver](https://github.com/torvalds/linux/blob/master/drivers/input/keyboard/jornada680_kbd.c) — matrix/key-position reference.
- [NetBSD hpcsh support status](https://wiki.netbsd.org/ports/hpcsh/hpcsh_support_status/) — platform reference.
- [Tang Nano 20K SDRAM example](https://github.com/nand2mario/sdram-tang-nano-20k) — board memory wiring reference.
- [Custom compact Windows CE target profile](docs/WINDOWS_CE_TARGET.md).
- [620LX-specific register map and hardware notes](docs/PLATFORM_620LX.md).

`Next186-Tang-Nano-20K` is used as a read-only board-level reference. No files in that repository are modified by this project.
