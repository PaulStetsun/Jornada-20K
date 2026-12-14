# Jornada-20K

An experimental FPGA-native handheld-computer platform for the **Sipeed Tang Nano 20K**, using the **HP Jornada 620LX / SH7709** as the hardware reference.

The long-term goal is to run Windows CE on a recreated Jornada-class SoC implemented in RTL. This repository is not a PC emulator running on a soft CPU: the SH-3-compatible CPU, bus fabric and peripherals are intended to execute directly in the FPGA.

The 620LX's native 640×240 screen is **8:3**, not 16:9. This target was selected for SH7709/CE platform compatibility. HDMI output scaling can change the presentation, but a native 16:9 guest display mode would require a different display driver/BSP and must not distort the original 640×240 mode.

> **Current state:** the SH7709-family CPU core, MMU path, board-level HDMI test raster, Companion mouse input, PS/2 keyboard-to-matrix bridge and several simulation tests are in the repository. The current top still uses a temporary NOP ROM source. It does **not** boot Windows CE, and the SDRAM path has not yet been proven by read/write testing on the physical board.

## Target platform

The selected reference is the **HP Jornada 620LX**, not the Jornada 720.

| Item | Jornada 620LX reference | Tang Nano 20K project |
|---|---|---|
| CPU | Hitachi SH7709 / SH-3, 75 MHz | HyperSquid3 SH-3 RTL core, presently driven from the project's 64.8 MHz PLL output |
| OS generation | Windows CE 2.0 / Handheld PC | No CE image booted yet |
| Display | 640×240 colour LCD, 256 colours | 640×480 HDMI test raster with a centred 640×240 logical area |
| RAM | 16 MiB | 8 MiB on-board 32-bit SiP SDRAM |
| Companion I/O | HD64461 and board-specific peripherals | HD64461 not implemented yet |
| Keyboard | 8×16 scanned matrix on SH7709 PFC | PS/2 Set-2 input translated to the 620LX matrix |
| Pointer | Original platform touch input | USB mouse via FPGA Companion, currently converted to logical pen coordinates for the test image |

The memory sizes are **not equivalent**: the original 620LX has 16 MiB, while the Tang Nano 20K has 8 MiB. A stock Jornada ROM must not be assumed to work with this smaller physical memory. A realistic CE target will need a custom Windows CE BSP/OAL configured for the available map, or additional RAM hardware.

More details and the known platform map are in [docs/PLATFORM_620LX.md](docs/PLATFORM_620LX.md).

## Current RTL

### CPU and SoC

The project contains the imported HyperSquid3 SH-3 CPU/SoC RTL under `rtl/cpu/hs3/`, with its upstream BSD license retained. The 128-entry, 4-way SH-3 MMU/TLB model is connected in the CPU memory path and enabled by the Jornada top. MMU support is not a substitute for complete SH7709 silicon compatibility: the core and peripheral subset still need platform-specific validation.

The SoC includes the SH7709-family bus controller (BSC), interrupt controller, timers, RTC, I/O ports and DMA-related logic from the selected core source. The Jornada top currently does not supply a real CE boot ROM or a complete platform firmware image.

### SDRAM

The Tang Nano 20K's internal memory is a 64-Mbit, 32-bit SDR SDRAM (8 MiB). The project connects the SH7709 BSC SDRAM pins to Gowin's on-board SDRAM ports through `rtl/memory/jornada_sh7709s_sdram_pins.v`.

The current pin adapter is written for the selected BSC configuration:
- Area 3 selected as SDRAM.
- 32-bit SDRAM data bus.
- AMX = `0111`, matching the 2K-row × 256-column × 4-bank × 32-bit geometry.
- BSC multiplexed address pins A[12:2] feed SDRAM A[10:0].
- Physical BSC A[14:13] feed SDRAM BA[1:0] for bank-addressed commands; MRS, auto-refresh and precharge-all use BA=00.

The pin translation has a standalone simulation test. That test proves the adapter's command/address wiring logic only. **It does not prove that the BSC has been configured, that the SDRAM has been initialized, or that physical memory reads and writes work on the board.** The BSC startup configuration and a memory read/write test remain required before the memory can be called operational.

### Display and pointer

The current HDMI path renders a test raster at 640×480 with the Jornada-shaped 640×240 logical area. It is not yet an HD64461 LCD-controller implementation and does not scan out a framebuffer written by the CPU.

The RP2040/Pico-compatible MiSTle FPGA Companion SPI interface receives HID packets. The mouse parser and touch-coordinate adapter move a logical pointer in the test image. The original HD64461/ADC touch path is not implemented.

### Keyboard — PS/2

A standard PS/2 keyboard connects directly to the Tang Nano 20K:
- **Pin 27:** PS/2 clock.
- **Pin 28:** PS/2 data.

The FPGA receives PS/2 Set-2 frames and translates supported make/break codes into the Jornada 620LX's scanned 8×16 matrix. When the SH7709 scans a matrix column through PD/PE, the bridge presents the corresponding active-low row bits on PTC/PTF, matching the expected PFC read path.

The current bridge is receive-only. It does not yet send host commands (for example, keyboard LED control or an explicit scan-set selection command). It assumes the keyboard is already transmitting Set 2. Common alphanumeric keys, modifiers, function keys and keypad keys are mapped; extended E0 keys and some special keys are not mapped yet. See [docs/INPUT_620LX.md](docs/INPUT_620LX.md) for the matrix and wiring details.

The PS/2 electrical interface is open-collector. Use the board's 3.3 V pull-ups as constrained; do not apply 5 V logic directly to FPGA pins.

### Mouse — FPGA Companion

The mouse remains connected through the external FPGA Companion MCU (such as a Raspberry Pi Pico/RP2040). The SPI pin assignment is:

| Signal | Tang Nano 20K FPGA pin |
|---|---:|
| `mcu_spi_csn` | 56 |
| `mcu_spi_sck` | 54 |
| `mcu_spi_mosi` | 41 |
| `mcu_spi_miso` | 42 |
| `mcu_spi_irq` | 51 |
| GND | GND |

The corresponding firmware and wiring information are maintained by [MiSTle-Dev/FPGA-Companion](https://github.com/MiSTle-Dev/FPGA-Companion).

## Build

The Gowin project is `Jornada_20K.gprj`. It selects `jornada_sh7709s_top` as the top module through `build.tcl`.

1. Open `Jornada_20K.gprj` in Gowin EDA.
2. Select `jornada_sh7709s_top` as the top module (the `build.tcl` setup script selects this top for the scripted flow).
3. Confirm the selected device is `GW2AR-18C / GW2AR-LV18QN88C8/I7`.
4. Run synthesis and Place & Route.
5. Review timing and I/O reports before loading a bitstream.

A successful Verilator lint is not the same as a Gowin synthesis, timing-closure result or a working physical bitstream.

## Simulation and CI

The GitHub Actions workflow `.github/workflows/rtl-smoke.yml` contains the following checks:

| Check | What it exercises |
|---|---|
| Video/mouse smoke test | Raster timing and Companion mouse-to-touch logic |
| SH7709 MMU/TLB test | Translation, page sizes, ASID, direct segments and access protection |
| SDRAM pin-map test | BSC address/control/DQ pin adapter and SDRAM command bank selection |
| PS/2 keyboard test | Set-2 receive, parity, make/break and matrix scan responses |
| SH-3 CPU regression | Upstream HyperSquid3 CPU testbench |
| Board-top lint | SystemVerilog elaboration/lint of the integrated Jornada top |

Standalone Icarus Verilog tests can be run from the repository root:

```sh
iverilog -g2012 -s tb_jornada_smoke -o smoke.vvp \
  rtl/video/jornada_vga_timing.v \
  rtl/input/jornada_companion_mouse.v \
  rtl/input/jornada_mouse_touch.v \
  sim/tb_jornada_smoke.v
vvp smoke.vvp

iverilog -g2012 -s tb_sh7709s_mmu -o mmu.vvp \
  rtl/cpu/sh7709s_mmu.sv sim/tb_sh7709s_mmu.sv
vvp mmu.vvp

iverilog -g2012 -s tb_jornada_sdram_pins -o sdram_pins.vvp \
  rtl/memory/jornada_sh7709s_sdram_pins.v sim/tb_jornada_sdram_pins.sv
vvp sdram_pins.vvp

iverilog -g2012 -s tb_jornada_ps2_keyboard -o ps2_keyboard.vvp \
  rtl/input/jornada_ps2_keyboard.v sim/tb_jornada_ps2_keyboard.v
vvp ps2_keyboard.vvp
```

The board-top lint and full SH-3 CPU regression are invoked by the GitHub Actions workflow.

## Remaining work before Windows CE

The current project is a bring-up platform, not a CE-capable finished PDA. The major unfinished items are:

1. **Boot and memory:** configure BCR/WCR/MCR and refresh for the actual board clock and SDRAM; initialize the device; add a real boot ROM/loader; verify physical SDRAM reads, writes, refresh and data retention. The present top returns a temporary SH-3 NOP pattern for area-0 ROM fetches.
2. **HD64461:** implement the register map, interrupt/timer/UART/audio blocks required by the 620LX platform, and the LCD controller/framebuffer DMA path.
3. **Display:** replace the test pattern with CPU-visible framebuffer scanout and implement the expected CE display modes/palette behaviour.
4. **Input:** extend the PS/2 Set-2 keymap and add keyboard command support; implement the native HD64461/SH7709 touch/ADC and board interrupt path. The Companion mouse is presently a test-image pointer source.
5. **Windows CE platform support:** obtain a lawful 620LX ROM or build a compatible CE 2.0 BSP/OAL for the reduced RAM map; match boot, memory, interrupt and device expectations; then test boot stage by stage.
6. **Hardware validation:** synthesize, close timing, program a Tang Nano 20K and verify HDMI, PS/2, Companion SPI and SDRAM electrically on the actual board.

## Reference and provenance

- [HyperSquid3 SH-3 core](https://github.com/ika-musume/HS3) — imported source; see the retained [upstream license](rtl/cpu/hs3/LICENSE).
- [MiSTle FPGA Companion](https://github.com/MiSTle-Dev/FPGA-Companion) — Companion MCU protocol/firmware.
- [Linux Jornada 620/660/680/690 keyboard driver](https://github.com/torvalds/linux/blob/master/drivers/input/keyboard/jornada680_kbd.c) — reference for the 620LX key matrix and key positions.
- [NetBSD hpcsh port](https://wiki.netbsd.org/ports/hpcsh/hpcsh_support_status/) — Jornada platform information.
- [Tang Nano 20K SDRAM controller example](https://github.com/nand2mario/sdram-tang-nano-20k) — on-board SDRAM geometry and example wiring.
- [Platform details and register windows](docs/PLATFORM_620LX.md).

The original [Next186-Tang-Nano-20K project](https://github.com/PaulStetsun/Next186-Tang-Nano-20K) is used as a read-only board-level reference. This repository does not modify it.
