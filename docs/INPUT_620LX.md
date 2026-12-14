# Jornada 620LX keyboard and touch input

The HP Jornada 620LX does **not** expose a PC-style 8042 keyboard/mouse controller. The SH7709 reads an 8×16 keyboard matrix and obtains touch coordinates through its on-chip ADC and pen-down input. This project translates Companion and direct PS/2 keyboard events into those platform-native signals.

## Input sources

### RP2040 FPGA Companion

USB HID devices connected to the RP2040/Pico-compatible Companion are carried to the FPGA over SPI:

| Signal | Tang Nano 20K package pin |
|---|---:|
| SPI CSn | 56 |
| SPI SCK | 54 |
| SPI MOSI | 41 |
| SPI MISO | 42 |
| SPI IRQ | 51 |

The Companion HID target uses command 1 for keyboard transitions (one byte: release flag plus 7-bit HID usage) and command 2 for mouse packets (buttons, relative X and Y). The Companion SPI parser, keyboard adapter, mouse decoder and Jornada input state run in the SH7709 clock domain.

### Direct PS/2 keyboard fallback

A PS/2 Set-2 keyboard can also connect directly to FPGA pins:

| Signal | FPGA package pin | Direction at FPGA |
|---|---:|---|
| Clock | 27 | Input |
| Data | 28 | Input |

Both lines are open-collector and use 3.3 V pull-ups configured in `constraints/Jornada_20K.cst`. The bridge is receive-only and expects scan-code set 2. Do not connect 5 V logic directly to FPGA pins.

## Keyboard matrix path

Both keyboard sources close contacts in the same Jornada 8-column × 16-row matrix:

- Companion HID events pass through `rtl/input/jornada_companion_keyboard.v`.
- Direct Set-2 frames pass through `rtl/input/jornada_ps2_keyboard.v`.
- Their active-low PTC/PTF row outputs are combined; keys from both sources can remain held simultaneously.
- The SH7709 PFC selects one of eight columns; the bridge returns the 16 active-low row-sense bits on PTC[7:0] and PTF[7:0].

| Matrix column | SH7709 scan output |
|---:|---|
| 0 | PTD1 |
| 1 | PTD5 |
| 2 | PTD7 |
| 3 | PTE0 |
| 4 | PTE1 |
| 5 | PTE3 |
| 6 | PTE6 |
| 7 | PTE7 |

Matrix position numbering is `column * 16 + row`. Common alphanumeric keys, modifiers, function, navigation and keypad keys are mapped. Unknown keys are ignored. Keyboard host commands, LED control and full international layouts are not implemented.

## Mouse-to-touch path

The Companion mouse is translated into the **native SH7709 touch-panel interface**, not a PC PS/2 mouse controller. The logical pointer is bounded to the Jornada panel area (640×240).

The NetBSD Jornada 620LX touch driver provides the hardware reference:
- PTH3 / PHDR bit 3 is the pen-down input.
- SH7709 ADC channel 1 is touch Y.
- SH7709 ADC channel 2 is touch X.
- SCPT/SCPDR bit 5 enables scanning, bit 1 selects Y and bit 0 selects X.

The FPGA top maps the Companion mouse left button to PTH3 and mouse coordinates to ADC values. The raw coordinate range approximates the published driver calibration: X 38–950 and Y 80–900.

### ADC registers and BSC decode

The BSC routes the ADC register aperture to `rtl/cpu/hs3/peri/sh7709s_adc.sv`:

| Register | Area-1 offset | Function |
|---|---:|---|
| ADDRAH / ADDRAL | 0x80 / 0x82 | ADC channel 0 |
| ADDRBH / ADDRBL | 0x84 / 0x86 | ADC channel 1 (Y) |
| ADDRCH / ADDRCL | 0x88 / 0x8A | ADC channel 2 (X) |
| ADDRDH / ADDRDL | 0x8C / 0x8E | ADC channel 3 |
| ADCSR | 0x90 | ADF, ADIE, ADST and channel selection |
| ADCR | 0x92 | ADC trigger/scan control |

The P2 alias used by the platform driver is `0xA4000080–0xA400009F`; the BSC routes it through area 1. The model implements bounded single-channel conversions, 10-bit ADDRxH/L formatting, ADST/ADF/ADIE handling and an ADC interrupt request. It also checks the live SCPT output/enable pins before returning Y or X. Unused ADC channels currently return zero.

This is an initial digital model, not an analog circuit simulation or a full SH7709 ADC implementation. It does not yet model panel impedance, settling noise or every ADC mode.

### HDMI cursor clock crossing

Mouse coordinates and touch state are held in the SH7709 clock domain. `jornada_pen_video_cdc.v` uses a toggle handshake to transfer a coherent X/Y snapshot into the HDMI pixel clock domain for the test cursor.

## Simulation

Run from the repository root:

```sh
# Direct PS/2 keyboard receiver
iverilog -g2012 -s tb_jornada_ps2_keyboard -o ps2_keyboard.vvp \
  rtl/input/jornada_ps2_keyboard.v sim/tb_jornada_ps2_keyboard.v
vvp ps2_keyboard.vvp

# Companion HID keyboard
iverilog -g2012 -s tb_jornada_companion_keyboard -o companion_keyboard.vvp \
  rtl/input/jornada_companion_keyboard.v sim/tb_jornada_companion_keyboard.v
vvp companion_keyboard.vvp

# SH7709 ADC register/conversion model
iverilog -g2012 -s tb_sh7709s_adc -o adc.vvp \
  rtl/cpu/hs3/peri/sh7709s_adc.sv sim/tb_sh7709s_adc.v
vvp adc.vvp
```

All three tests are part of `.github/workflows/rtl-smoke.yml`.

## References

- [Linux Jornada 6xx keyboard driver](https://github.com/torvalds/linux/blob/master/drivers/input/keyboard/jornada680_kbd.c) — matrix layout reference.
- [NetBSD Jornada 620LX touch driver](https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/j6x0tp.c) — PTH3, ADC channels and SCPT scan sequence.
- [Next186 Companion HID adapter](https://github.com/PaulStetsun/Next186-Tang-Nano-20K/blob/main/src/companion/hid_pc.v) — Companion command and packet format. This project maps events to Jornada-native hardware instead of an 8042.
