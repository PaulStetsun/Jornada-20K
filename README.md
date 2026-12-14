# Jornada-20K

FPGA-native SH-3 handheld-computer project for the **Sipeed Tang Nano 20K**. The HP Jornada 620LX / Hitachi SH7709 is a useful peripheral reference, not a requirement to reproduce that exact PDA. The target is a custom compact SH-3 handheld capable of running a suitably built Windows CE image.

The goal is to run Windows CE natively on a custom SH-3 system. This is not a PC emulator or software CPU emulator: the CPU and selected SoC/peripheral logic execute as RTL in the FPGA.

> **Current milestone: integrated SH-3 bring-up platform. Windows CE does not boot yet.** The top combines the HS3 SH-3 core, MMU bridge, native BSC, board SDRAM, HDMI test raster, Companion HID keyboard-to-matrix adapter, Companion mouse-to-ADC touch adapter, and direct PS/2 keyboard fallback. The generated bare-metal ROM configures and tests SDRAM. CI tests the RTL blocks and integrated board top; Gowin synthesis, place-and-route, timing closure and physical board operation still need to be checked.

## Hardware target

| Item | HP Jornada 620LX reference | Tang Nano 20K implementation |
|---|---|---|
| CPU | Hitachi SH7709 / SH-3, 75 MHz | HyperSquid3 SH-3 RTL, 64.8 MHz project clock |
| OS | Windows CE 2.0 / Handheld PC generation | Custom CE 2.x BSP/OAL target; not booted yet |
| Display | 640×240 colour LCD | 640×480 HDMI test raster; logical 640×240 area centred |
| RAM | 16 MiB | 8 MiB embedded 32-bit SDR SDRAM; reduced-memory custom target |
| Keyboard | Scanned 8×16 matrix | Companion USB HID or direct PS/2 Set-2 translated to the matrix |
| Pointer | SH7709 ADC touch panel | Companion USB HID mouse translated to ADC channels 1/2 and PTH3 |
| Companion | HD64461 | Partial SH7709 peripheral models + Companion storage/input adapters |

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
Both keyboard sources close the Jornada's native 8×16 matrix. A USB HID keyboard connected to the RP2040 Companion sends make/release events over SPI; a separate direct PS/2 Set-2 keyboard can connect to the FPGA:

| Direct PS/2 signal | Tang Nano 20K package pin |
|---|---:|
| Clock | 27 |
| Data | 28 |

The Companion path maps HID usages to matrix contacts in `jornada_companion_keyboard.v`. The direct PS/2 path receives 11-bit Set-2 frames in `jornada_ps2_keyboard.v`. Both row outputs are combined, so keys from both sources can remain held simultaneously. Common alphanumeric, modifier, function, navigation and keypad keys are mapped; unknown keys are ignored. The direct PS/2 receiver is read-only and does not send host commands or control keyboard LEDs.

The direct PS/2 lines are open-collector and use 3.3 V pull-ups. **Do not connect 5 V logic directly to FPGA pins.**

### Mouse and touch input
A USB HID mouse connected to the RP2040 Companion sends relative motion and button state over SPI. The FPGA maps the mouse into the Jornada touch panel:
- logical pointer coordinates are bounded to 640×240;
- SH7709 ADC channel 1 returns Y and channel 2 returns X through ADDRB/ADDRC;
- ADCSR/ADCR and the 10-bit result registers are modelled in `sh7709s_adc.sv`;
- SCPT axis selection is checked before sampling, and PTH3 reflects pen-down (left button).

The HDMI cursor uses a toggle handshake to transfer a coherent coordinate snapshot into the pixel clock domain. This is an initial digital touch-panel model, not a complete analog ADC or HD64461 implementation. It is not a PC-style PS/2 mouse port: the Companion receives USB HID and the FPGA exposes the Jornada-native touch interface.

### Companion sector storage
- SH-3 P2 alias `0xA4000200..0xA400021F` exposes command/status, drive, 32-bit LBA, sector count and a data FIFO.
- The 512-byte sector buffer is built from four Gowin 256×8 synchronous BSRAM banks; the BSC applies an extra wait cycle for its read path.
- Companion SPI target 3 transports sector payloads between the RP2040 side and the FPGA. The block protocol has a standalone regression test.
- The low-level freestanding SH-3 driver is in `software/ce_bsp/sh7709_sdc.c`; it implements one-sector read/write calls, bounded waits and drive selection. Multi-sector transfers are performed by looping over single-sector commands.
- The FPGA controller accepts one sector per command at present; the `SECTOR_COUNT` register is retained for protocol compatibility but values greater than one are not yet processed as a burst.
- The Companion firmware and CE block-device wrapper are still required for end-to-end CE storage. The onboard microSD socket pins are kept separate and parked safely; this is not a native SD-card electrical controller.

### Windows CE image preflight and packaging

The repository includes a host-side validator for Platform Builder `NK.BIN` / MSBIN files and a raw image packer:

```sh
python3 tools/check_ce_image.py NK.BIN
python3 tools/check_ce_image.py NK.BIN --json
python3 tools/pack_ce_boot_image.py NK.BIN CEBOOT.img \
  --ram-start 0xAC000000 --ram-size 0x7F0000
```

The packer creates a raw image with a `JCEBOOT1` manifest at LBA 0 and the exact Windows CE `NK.BIN` byte stream from LBA 1. The SH-3 code can parse the manifest, fetch sectors through Companion SDC and stream the MSBIN records into the declared SDRAM window.

The validator checks container structure and per-record checksums; it does not prove that the image contains a usable SH-3 CE kernel, ROMHDR/TOC, or matching BSP/OAL. The packer verifies that the image's load records fit the RAM window you supply. Only use the current Area-3 P2 alias (`0xAC000000`, 8 MiB) when the CE BSP is deliberately configured for that mapping.

**The reset ROM now calls the C loader after SDRAM validation and jumps to the MSBIN entry point if all checks succeed.** The Companion must expose `CEBOOT.img` as drive A. A real Windows CE image/BSP has not yet been supplied or booted, and the FPGA/SDRAM hardware path still needs Gowin P&R and physical validation.

### Companion mouse wiring

| Signal | FPGA pin |
|---|---:|
| SPI CSn | 56 |
| SPI SCK | 54 |
| SPI MOSI | 41 |
| SPI MISO | 42 |
| SPI IRQ | 51 |
| GND | GND |

USB HID keyboard and mouse devices connect to the Companion MCU; the direct PS/2 pins are an optional keyboard fallback. There is no direct PS/2 mouse connector in this board top.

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
- HDMI raster / Companion mouse smoke test.
- Companion HID keyboard-to-matrix make/release test.
- SH7709 ADC conversion, data format, SCPT axis selection and interrupt request test.
- Companion SDC command/status, IRQ, LBA, 512-byte BSRAM stream and CPU/MCU data-path test.
- SH7709S MMU/TLB translation and protection test.
- SDRAM pin translation and phase-clock tests.
- PS/2 Set-2 receive, parity, make/break, multiple pressed keys, E0 extended-key handling, E1 Pause suppression, and matrix scanning.
- Boot ROM assembly/content test.
- HyperSquid3 CPU-core regression.
- Gowin project manifest preflight and integrated board-top Verilator lint.

These automated tests verify RTL components and elaboration. They do not establish Gowin synthesis success, timing closure, correct electrical operation, or Windows CE compatibility.

## Work still required for Windows CE

1. Validate SDRAM initialization, timing, byte lanes and refresh on the physical board; add a longer retention/address test.
2. Add an actual memory-backed boot path and a loader for user-supplied firmware.
3. Build or obtain a valid Windows CE 2.x SH-3 image and implement its board-specific startup/OAL for the 8 MiB memory map, exception vectors, page tables, timers and interrupt routing.
4. Implement the CE-facing display path: framebuffer storage, a minimal LCD/display controller and scanout. The present HDMI output is only a test raster.
5. Finish and validate the Companion SDC firmware protocol and add the CE block-device driver; test sectors, errors, timeouts and media changes end to end.
6. Add the remaining UART/audio/serial facilities required by the selected CE image. The Next186-compatible physical pins are reserved and currently held at safe idle levels.
7. Run the complete Gowin flow, inspect resource/timing closure, then validate the bitstream and CE boot on physical hardware.

## References and provenance

- [HyperSquid3 SH-3 core](https://github.com/ika-musume/HS3) — imported RTL and retained upstream license.
- [MiSTle FPGA Companion](https://github.com/MiSTle-Dev/FPGA-Companion) — Companion MCU protocol.
- [Linux Jornada 6xx keyboard driver](https://github.com/torvalds/linux/blob/master/drivers/input/keyboard/jornada680_kbd.c) — matrix/key-position reference.
- [NetBSD hpcsh support status](https://wiki.netbsd.org/ports/hpcsh/hpcsh_support_status/) — platform reference.
- [Tang Nano 20K SDRAM example](https://github.com/nand2mario/sdram-tang-nano-20k) — board memory wiring reference.
- [Custom compact Windows CE target profile](docs/WINDOWS_CE_TARGET.md).
- [620LX-specific register map and hardware notes](docs/PLATFORM_620LX.md).

`Next186-Tang-Nano-20K` is used as a read-only board-level reference. No files in that repository are modified by this project.
