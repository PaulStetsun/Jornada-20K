# Jornada 620LX keyboard input bridge

## Electrical connection

The Tang Nano 20K exposes the direct keyboard port on the same pins used by the author's Next186 board design:

| Signal | FPGA package pin | Direction at FPGA |
|---|---:|---|
| PS/2 Clock | 27 | Input |
| PS/2 Data | 28 | Input |

Both pins have `PULL_MODE=UP` configured in `constraints/Jornada_20K.cst`. The keyboard's clock and data lines are open-collector. The FPGA bridge is receive-only; it does not drive the PS/2 lines. Keep the interface at the board's 3.3 V logic level.

## Why this is a matrix bridge

The HP Jornada 620LX does not expose a PC-style PS/2 keyboard controller. Its keyboard is an 8-column × 16-row matrix scanned by the SH7709 PFC. The scan routine selects one of eight drive lines:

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

The 16 row-sense lines are split over PTC and PTF. Matrix position numbering is `column * 16 + row`. The bridge keeps a 128-bit pressed-key bitmap. While the SH7709 drives a column low, the bridge returns the corresponding active-low row bits on PTC[7:0] and PTF[7:0].

This means the CPU and operating system see the Jornada-style matrix scan, rather than an unrelated injected scan-code register.

## PS/2 protocol handling

`rtl/input/jornada_ps2_keyboard.v` implements:
- Two-flop input synchronizers and an 8-sample digital filter for PS/2 Clock and Data.
- 11-bit receive frames: start, eight data bits (LSB first), odd parity and stop.
- Set-2 make codes and the `F0` break prefix.
- `E0` extended prefix recognition. Extended keys without a verified 620LX matrix position are ignored rather than aliased to keypad keys.
- `E1` Pause-sequence suppression.
- A key-state bitmap so a key remains electrically pressed until its break code arrives.

The bridge does not yet transmit host commands. In particular, it does not set keyboard LEDs or request a scan-code set. The attached keyboard is expected to send **scan-code set 2** after power-up. Common alphanumeric, modifier, function and keypad keys are mapped; unusual multimedia/Japanese-only keys and unmapped extended keys are ignored.

## Keymap and tests

The Icarus Verilog test sends real PS/2 bit frames and checks:
- A, keypad 5 and Space make/break against their expected matrix coordinates.
- Two keys held in different columns simultaneously, followed by releasing only one key.
- An unmapped E0 Up sequence is not misreported as keypad 8.
- The complete seven-byte Pause sequence is suppressed.
- Bad parity is reported and must not alter the matrix state.

Run the test from the repository root:

```sh
iverilog -g2012 -s tb_jornada_ps2_keyboard -o ps2_keyboard.vvp \
  rtl/input/jornada_ps2_keyboard.v sim/tb_jornada_ps2_keyboard.v
vvp ps2_keyboard.vvp
```

The same test is part of `.github/workflows/rtl-smoke.yml`.

## Reference

The scanned matrix drive/sense arrangement and key positions were cross-checked against the Linux Jornada 620/660/680/690 keyboard driver:
https://github.com/torvalds/linux/blob/master/drivers/input/keyboard/jornada680_kbd.c

The project implements its own RTL receiver and matrix bridge; it does not copy the Linux driver into hardware.
