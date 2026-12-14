# Tang Nano 20K hardware bring-up

This checklist is for the **Jornada-20K SH7709 bring-up build**. The current ROM boots a small SH-3 BSC/SDRAM test program, not Windows CE.

## 1. Gowin build

From the repository root:

```sh
python3 tools/check_gowin_project.py
gw_sh build.tcl
```

In the GUI, open `Jornada_20K.gprj`, verify **SystemVerilog 2017** under Project → Configuration → Synthesis → General, select `jornada_sh7709s_top` as top if necessary, then run Synthesize, Place & Route and Generate Bitstream. Review the reports before programming the board.

Static preflight and Verilator lint do not replace vendor synthesis/P&R. Gowin synthesis, timing closure and physical operation must be checked on the local machine and board.

## 2. Connections

| Connection | FPGA package pin | Notes |
|---|---:|---|
| Direct PS/2 Clock | 27 | Open-collector, 3.3 V pull-up |
| Direct PS/2 Data | 28 | Open-collector, 3.3 V pull-up |
| Companion SPI CSn | 56 | RP2040/Pico Companion |
| Companion SPI SCK | 54 | RP2040/Pico Companion |
| Companion SPI MOSI | 41 | RP2040/Pico Companion |
| Companion SPI MISO | 42 | RP2040/Pico Companion |
| Companion IRQ | 51 | Inactive high in this build |

Connect a common ground between the FPGA and Companion. USB HID keyboard/mouse devices connect to the Companion; they do not connect directly to FPGA pins. The Companion keyboard events are mapped to the Jornada matrix, and mouse events are mapped to the Jornada touch ADC/PTH3 input.

The direct PS/2 socket on pins 27/28 is an optional keyboard fallback. It is receive-only and expects Set 2. Both lines are open-collector; keep pull-ups at 3.3 V. **Do not connect 5 V logic directly to FPGA pins.** There is no direct PS/2 mouse connector in this top.

## 3. SDRAM signal polarity

The SH7709 BSC's `WE_n[3:0]` pins are multiplexed. During ordinary asynchronous bus cycles they are active-low write strobes; during native SDRAM cycles they carry the active-high DQM mask. The SDRAM adapter therefore connects the SDRAM-mode value directly to `O_sdram_dqm`. **Do not invert DQM.**

## 4. First power-on result

The generated boot ROM configures the BSC, refresh and SDRAM mode, then writes and reads selected row/bank/top-of-memory signatures and tests byte/halfword lanes.

Tang Nano 20K LEDs are active-low:

| LED | Meaning |
|---|---|
| LED0 | Lit = ROM reached PASS after its current SDRAM checks |
| LED1 | Lit = ROM reached FAIL after a readback mismatch |
| LED2 | SDRAM CS3 activity |
| LED3 | SDRAM RAS3L activity |
| LED4 | Companion SPI activity, direct PS/2 key event or Companion key event |
| LED5 | Companion mouse left-button / logical pen-down |

LED0 and LED1 latch until reset. PASS is a useful first hardware milestone, not full SDRAM qualification. It does not prove long-duration retention, all address lines, all lane combinations or Windows CE stability.

## 5. HDMI and input expectations

- HDMI output is 640×480. The logical Jornada panel region is 640×240 and centred vertically; the original display ratio is 8:3.
- The current blue/teal image is a hardware test pattern, not a Windows CE desktop or CPU-written framebuffer.
- A Companion USB HID mouse moves the HDMI test cursor and drives the SH7709 touch model: ADC channel 1 = Y, channel 2 = X, PTH3 = pen-down.
- The ADC model checks SCPT axis selection before returning Y or X. The ADC unit test covers single-channel conversion and register formatting.
- A Companion USB HID keyboard and a direct PS/2 keyboard both close the Jornada 8×16 matrix. The direct PS/2 path expects Set 2.

## 6. What a successful first test does not mean

A lit PASS LED does not mean Windows CE has booted. The HD64461 system/LCD controller, framebuffer and LCD DMA, memory-backed firmware loader, CE bootloader/OAL and CE-compatible 8 MiB memory map are still outstanding. The ADC/touch RTL is a digital model; it still needs full driver and physical-board validation.

Report Gowin synthesis/P&R results and the LED0/LED1 state from the physical board before treating the platform or SDRAM interface as hardware-validated.
