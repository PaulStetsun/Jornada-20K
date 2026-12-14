# Tang Nano 20K hardware bring-up

This checklist is for the **Jornada-20K SH7709 bring-up build**. It is not a Windows CE installation guide: the current bitstream boots a small SH-3 memory-test ROM, not the 620LX CE image.

## 1. Build the FPGA image

From the repository root:

```sh
python3 tools/check_gowin_project.py
gw_sh build.tcl
```

On Windows, the Gowin shell may be named `gw_sh.exe`. The script selects `jornada_sh7709s_top` and invokes Gowin's complete `run all` flow. The build must finish synthesis, Place & Route and bitstream generation. Check the Gowin timing report and all I/O/PLL warnings; the static project checker and GitHub Actions lint are not substitutes for that vendor build.

Program the generated bitstream using Gowin Programmer. The exact output filename is determined by the installed Gowin version and project output directory.

## 2. Basic connections

| Connection | FPGA package pin | Notes |
|---|---:|---|
| PS/2 Clock | 27 | Open-collector, pull-up to 3.3 V |
| PS/2 Data | 28 | Open-collector, pull-up to 3.3 V |
| Companion SPI CSn | 56 | RP2040/Pico Companion |
| Companion SPI SCK | 54 | RP2040/Pico Companion |
| Companion SPI MOSI | 41 | RP2040/Pico Companion |
| Companion SPI MISO | 42 | RP2040/Pico Companion |
| Companion IRQ | 51 | Active-low/inactive-high in the current top |

Connect a common ground between the FPGA board, PS/2 keyboard interface and Companion MCU. The PS/2 port must remain at the FPGA's 3.3 V logic level; do not connect 5 V logic directly to FPGA pins. The keyboard bridge expects PS/2 scan-code set 2 and is currently receive-only.

The mouse is not connected to the PS/2 socket. It arrives as USB HID through the MiSTle FPGA Companion MCU over SPI.

## 3. First power-on result

The boot ROM waits, programs the SH7709 BSC, configures SDRAM refresh and mode, then runs a memory test. It writes ten different signatures first and reads them back in a second pass, then checks byte and half-word writes. This is designed to catch common address-alias and DQM/lane errors.

LEDs are active-low on the Tang Nano 20K:

| LED | Meaning |
|---|---|
| LED0 | Lit = boot ROM reached PASS after every current SDRAM check |
| LED1 | Lit = boot ROM reached FAIL after a readback mismatch |
| LED2 | SDRAM CS3 activity |
| LED3 | SDRAM RAS3L activity |
| LED4 | Companion SPI activity, PS/2 key event or PS/2 frame error |
| LED5 | Mouse left-button / logical pen-down |

LED0 and LED1 are sticky until reset. If neither is lit, the CPU may not have reached the memory test or may be stalled before a terminal marker. If LED1 is lit, the current ROM indicates a readback mismatch; it does not yet identify which location failed.

LED0 PASS is a useful first hardware milestone, but it is not a full SDRAM qualification. It does not prove long-duration refresh retention, all address lines, all byte-lane combinations, temperature margins or full CE memory stability.

## 4. Video and input expectations

- HDMI test output is 640×480. The logical Jornada panel region is 640×240 centred vertically; the original Jornada 620LX aspect ratio is 8:3, not 16:9.
- The blue/teal image is a hardware test pattern, not a Windows CE desktop or a CPU-written framebuffer.
- A Companion USB mouse moves the test-image pointer; it is not yet wired through the original HD64461/ADC touch path.
- A PS/2 keyboard is translated into the Jornada 620LX 8×16 matrix through SH7709 PFC pins. Common alphanumeric, modifier, function and keypad keys are mapped. Extended E0 keys and host LED commands are not fully implemented.

## 5. What a successful first test does not mean

A lit PASS LED does not mean Windows CE has booted. The HD64461 register blocks, LCD controller/framebuffer DMA, full native touch/ADC path, CE bootloader/OAL and CE-compatible 8 MiB memory map are still outstanding. The original Jornada 620LX configuration has 16 MiB RAM; Tang Nano 20K provides 8 MiB, so a stock ROM is not assumed to fit.

Report the Gowin synthesis/Place & Route result and the LED0/LED1 state from the physical board before treating the SDRAM interface as validated.