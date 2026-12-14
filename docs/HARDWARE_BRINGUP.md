# Tang Nano 20K hardware bring-up

This checklist describes the SH7709S handheld build for the **Sipeed Tang Nano 20K**. The startup ROM initializes and checks SDRAM, initializes the onboard microSD card, reads a raw CEBOOT image and attempts to load its MSBIN payload. Windows CE itself is not yet proven to boot: a matching CE image/BSP and physical board validation are still required.

## 1. Gowin build

From the repository root:

```sh
python3 tools/check_gowin_project.py
gw_sh build.tcl
```

In the GUI, open `Jornada_20K.gprj`, verify **SystemVerilog 2017** under Project → Configuration → Synthesis → General, select `jornada_sh7709s_top` as top if necessary, then run Synthesize, Place & Route and Generate Bitstream. Review the reports before programming the board.

Static preflight and Verilator lint do not replace vendor synthesis/P&R. Gowin synthesis, timing closure and physical operation must be checked on the local machine and board.

## 2. Connections

### Onboard microSD slot

| Signal | FPGA package pin | Notes |
|---|---:|---|
| CSn | 81 | Active low |
| SCK | 83 | SPI mode 0 |
| MOSI / CMD | 82 | FPGA to card |
| MISO / DAT0 | 84 | Card to FPGA |
| DAT1 pull-up control | 80 | `spi_pup[0]`, held high |
| DAT2 pull-up control | 85 | `spi_pup[1]`, held high |

Insert the card into the Tang Nano 20K's onboard microSD slot. The firmware uses SPI mode 0: it starts at 337.5 kHz (64.8 MHz clock, divider 95) and switches to 10.8 MHz (divider 2) after the card initializes.

**The boot card is a raw image, not a FAT volume.** Create `CEBOOT.img` from a valid SH-3 B000FF/MSBIN `NK.BIN` using the commands in `docs/WINDOWS_CE_TARGET.md`, then write that image directly to the card with a raw-disk imaging tool. This overwrites the card contents. Do not merely copy the image file to a formatted filesystem.

### RP2040 FPGA Companion (keyboard only)

| Signal | FPGA package pin |
|---|---:|
| CSn | 56 |
| SCK | 54 |
| MOSI | 41 |
| MISO | 42 |
| IRQn | 51 |
| GND | GND |

Connect a common ground between the FPGA and Companion. Connect the USB keyboard to the RP2040 Companion. This SPI link is used only for HID keyboard events; it is not used for SD-card storage or mouse input. The FPGA holds the Companion IRQ inactive in this build.

### Direct PS/2 keyboard fallback

| Signal | FPGA package pin | Notes |
|---|---:|---|
| Clock | 27 | Open-collector, 3.3 V pull-up |
| Data | 28 | Open-collector, 3.3 V pull-up |

The direct PS/2 receiver expects Set 2 and is receive-only. Both Companion USB HID and direct PS/2 keyboard events close contacts in the same Jornada 8×16 matrix. Keep PS/2 pull-ups at 3.3 V. **Do not connect 5 V logic directly to FPGA pins.**

### Remaining shared board pins

The Next186-compatible UART and audio pins remain reserved at their original package locations (UART TX/RX 69/70, audio L/R 29/30). They are held at safe idle values until their SH-3 drivers are integrated. HDMI and SDRAM retain the existing board wiring.

## 3. First boot sequence

The generated SH-3 ROM performs these operations:

1. Configures the SH7709 BSC, refresh timing and SDRAM mode.
2. Writes and reads selected SDRAM row/bank/top-of-memory signatures and checks byte/halfword lanes.
3. Hands off to the second-stage loader.
4. Initializes the onboard microSD card over the native SPI host (CMD0/CMD8/ACMD41/CMD58, plus CMD16 for standard-capacity cards).
5. Reads the `JCEBOOT1` manifest from LBA 0, streams the MSBIN image from the following sectors, validates record checksums and address bounds, and jumps to the MSBIN entry point.

If the SD card is missing, its initialization times out, the manifest is invalid, or the image fails validation, the ROM reaches its FAIL marker. A validated MSBIN container still does not guarantee that the image is a runnable Windows CE build for this BSP.

## 4. SDRAM signal polarity

The SH7709 BSC's `WE_n[3:0]` pins are multiplexed. During ordinary asynchronous bus cycles they are active-low write strobes; during native SDRAM cycles they carry the active-high DQM mask. The SDRAM adapter therefore connects the SDRAM-mode value directly to `O_sdram_dqm`. **Do not invert DQM.**

## 5. Status LEDs

Tang Nano 20K LEDs are active-low:

| LED | Meaning |
|---|---|
| LED0 | Lit = startup ROM reached the SDRAM-pass handoff |
| LED1 | Lit = startup ROM reached the failure marker |
| LED2 | SDRAM CS3 activity |
| LED3 | SDRAM RAS3L activity |
| LED4 | Companion SPI activity, keyboard activity or PS/2 frame error |
| LED5 | Reserved; pointer/touch input is not connected in this build |

LED0 and LED1 latch until reset. LED0 means that the selected SDRAM checks passed; it does not mean the Windows CE kernel reached its entry point or booted successfully.

## 6. HDMI and input expectations

- HDMI output is 640×480. The logical Jornada-shaped region is 640×240 and centred vertically (8:3 ratio).
- The current image is a hardware test pattern, not a Windows CE desktop or CPU-written framebuffer.
- The RP2040 Companion supplies keyboard events only. The optional direct PS/2 keyboard remains active independently.
- Pointer/touch inputs are parked at inactive values. The SH7709 ADC model remains in the RTL, but it is not driven by a Companion mouse in this build.

## 7. What automated tests do not prove

The CI suite tests the SPI byte engine, an SD-card protocol model, Companion keyboard make/release events, PS/2 scanning, MMU/TLB, SDRAM pin translation/phase logic, boot-ROM content, software MSBIN parsing and the integrated top's elaboration. These tests do **not** establish:

- Successful Gowin synthesis, place-and-route or timing closure.
- Correct electrical operation of the onboard microSD slot or SDRAM on a physical board.
- Compatibility of an arbitrary CE image with the SH-3, memory map or OAL.
- A successful Windows CE boot or CE runtime block-device/FAT driver.

Before treating the platform as hardware-validated, run the complete Gowin flow, inspect timing/resource reports, program the FPGA, check LED0/LED1, and test boot with a known matching CE image on a physical microSD card.
