# Jornada-20K

FPGA-native SH-3 handheld-computer experiment for the **Sipeed Tang Nano 20K**. The hardware reference is the **HP Jornada 620LX / Hitachi SH7709**. The name is a project label: this is not a complete Jornada clone yet.

The goal is to run Windows CE natively on a recreated SH-3 platform. This is not a PC emulator or a software CPU emulator. The CPU and selected SoC peripherals execute as RTL in the FPGA.

> **Current milestone: integrated SH-3 bring-up platform. Windows CE does not boot yet.** The top combines the HS3 SH-3 core, MMU bridge, native BSC, board SDRAM, HDMI test raster, Companion HID keyboard-to-matrix adapter, Companion mouse-to-ADC touch adapter, and direct PS/2 keyboard fallback. The generated bare-metal ROM configures and tests SDRAM. CI tests the RTL blocks and integrated board top; Gowin synthesis, place-and-route, timing closure and physical board operation still need to be checked.

## Hardware target

| Item | HP Jornada 620LX reference | Tang Nano 20K implementation |
|---|---|---|
| CPU | Hitachi SH7709 / SH-3, 75 MHz | HyperSquid3 SH-3 RTL, 64.8 MHz project clock |
| OS | Windows CE 2.0 / Handheld PC | Not booted yet |
| Display | 640×240 colour LCD | 640×480 HDMI test raster; logical 640×240 area centred |
| RAM | 16 MiB | 8 MiB embedded 32-bit SDR SDRAM |
| Keyboard | Scanned 8×16 matrix | Companion USB HID or direct PS/2 Set-2 translated to the matrix |
| Pointer | SH7709 ADC touch panel | Companion USB HID mouse translated to ADC channels 1/2 and PTH3 |
| Companion | HD64461 | Not implemented yet |

The 8 MiB board RAM is half the reference 620LX memory. The project will need a Windows CE BSP/OAL configured for the reduced physical map, additional RAM hardware, or a different software target. An unmodified 620LX ROM must not be assumed to boot.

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

The Python check verifies project XML, device/part, required files, all HS3 source files, top selection in the TCL script, and that the CST pin names exist as top-level ports. It is only a static preflight check; it does not synthesize the design.

## Simulation and CI

The GitHub Actions workflow is `.github/workflows/rtl-smoke.yml`. The workflow runs on pushes and pull requests; check the repository Actions page for the latest result.

Current automated checks include:
- HDMI raster / Companion mouse smoke test.
- Companion HID keyboard-to-matrix make/release test.
- SH7709 ADC conversion, data format, SCPT axis selection and interrupt request test.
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
3. Implement the **HD64461** companion controller blocks required by the 620LX, especially system registers, interrupt routing, timers, UART and LCD controller.
4. Implement framebuffer storage, CPU-visible LCD registers and video DMA/scanout. The present HDMI output is only a test raster.
5. Validate the SH7709 ADC/PTH3 touch model with the CE touch driver, including the complete scan and interrupt sequence. The current model is digital and only covers the single-channel touch path.
6. Obtain a lawful 620LX ROM image or build a compatible Windows CE 2.0 BSP/OAL with the 8 MiB memory map; match reset, memory, interrupts, LCD and peripheral expectations.
7. Run the complete Gowin flow, inspect timing closure, then validate the bitstream on the physical board.

## References and provenance

- [HyperSquid3 SH-3 core](https://github.com/ika-musume/HS3) — imported RTL and retained upstream license.
- [MiSTle FPGA Companion](https://github.com/MiSTle-Dev/FPGA-Companion) — Companion MCU protocol.
- [Linux Jornada 6xx keyboard driver](https://github.com/torvalds/linux/blob/master/drivers/input/keyboard/jornada680_kbd.c) — matrix/key-position reference.
- [NetBSD hpcsh support status](https://wiki.netbsd.org/ports/hpcsh/hpcsh_support_status/) — platform reference.
- [Tang Nano 20K SDRAM example](https://github.com/nand2mario/sdram-tang-nano-20k) — board memory wiring reference.
- [Platform register map and notes](docs/PLATFORM_620LX.md).

`Next186-Tang-Nano-20K` is used as a read-only board-level reference. No files in that repository are modified by this project.
