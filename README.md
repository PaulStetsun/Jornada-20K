# Jornada-20K

Native FPGA handheld-computer project for the Sipeed Tang Nano 20K, using the HP Jornada 720 / StrongARM SA-1110 Windows CE 3.0 platform as the behavioural target.

## Project rules

- `Next186-Tang-Nano-20K` is a read-only reference. This repository is independent; the reference project is not modified.
- RTL is intended to execute directly in the FPGA. This is not a PC emulator hosted on a soft CPU running Linux.
- The initial milestone is board bring-up: RGB video, HDMI TMDS, and mouse-to-touch input through the existing RP2040 FPGA Companion protocol.
- The Windows CE target is not claimed to boot yet. A CE-compatible CPU with CP15/MMU, memory system, SA-1110-compatible system registers/interrupts/timers, SED1356 display interface, and a machine-specific boot/OAL path are required.

## First milestone: Jornada display/input bring-up

The first RTL milestone presents a Jornada-shaped 640x240 colour desktop test pattern in the centre of a 640x480 HDMI raster. A USB mouse connected through an RP2040 FPGA Companion moves a visible pointer and provides a left-button pen-down signal.

This is a hardware integration test, **not Windows CE** and not a framebuffer implementation. It is deliberately separated from the future SA-1110 SoC so that the display and input path can be tested before the CPU subsystem is integrated.

## Target hardware

- FPGA: Sipeed Tang Nano 20K, Gowin GW2AR-LV18QN88C8/I7.
- Reference clock: 27 MHz.
- HDMI output: 640x480p60 timing, RGB over TMDS.
- Input: MiSTle FPGA Companion SPI protocol, RP2040/Pico-compatible.
- Intended Jornada logical LCD: 640x240, RGB565 / 16-bit colour.
- Original machine reference: HP Jornada 720, Intel StrongARM SA-1110, Intel SA-1111, Epson SED1356, Windows CE 3.0 / Handheld PC 2000.

## Build

Open `Jornada_20K.gprj` in Gowin EDA. The command-line entry point is `build.tcl`.

The smoke test uses Icarus Verilog:

```sh
iverilog -g2012 -s tb_jornada_smoke -o smoke.vvp \
  rtl/video/jornada_vga_timing.v \
  rtl/input/jornada_companion_mouse.v \
  rtl/input/jornada_mouse_touch.v \
  sim/tb_jornada_smoke.v
vvp smoke.vvp
```

## Status

| Subsystem | Status |
|---|---|
| 640x480 raster timing | First milestone |
| Jornada 640x240 desktop test image | First milestone |
| HDMI TMDS output | First milestone; hardware validation required |
| RP2040 Companion mouse packet parser | First milestone |
| Mouse pointer / pen-down | First milestone |
| SDRAM controller integration | Not started |
| ARMv4 StrongARM-compatible CPU | Not started |
| CP15 and MMU/TLB | Not started |
| SA-1110 peripherals / interrupt controller | Not started |
| SA-1111 / PC Card / audio peripherals | Not started |
| SED1356-compatible register/memory interface | Not started |
| Windows CE 3.0 ROM boot | Not started |

## Memory constraint

The Tang Nano 20K's built-in SDRAM is 8 MiB in the reference design. An original Jornada 720 configuration uses substantially more RAM (commonly 32 MiB). An unmodified Jornada ROM must not be assumed to run with 8 MiB. The memory map and a realistic CE image/BSP plan must be resolved before claiming native CE compatibility.

## Licensing and provenance

The reusable HDMI TMDS encoder and Gowin clock wrappers are carried over from the author's read-only Next186 project; their source notices are retained. The Companion SPI slave is similarly based on the author's Next186 reference implementation. See [docs/references.md](docs/references.md).

This repository is experimental RTL. Synthesis, timing closure, and physical board behaviour must be verified on the target board before a bitstream is treated as working hardware.
