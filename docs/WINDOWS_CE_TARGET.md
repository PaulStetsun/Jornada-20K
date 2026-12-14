# Windows CE target profile: compact SH-3 handheld

## Target decision

The project targets a custom compact SH-3 Handheld PC, not an exact Jornada 620LX clone. The HP Jornada 620LX is a useful SH7709/keyboard reference, but its OEM ROM and peripherals are not assumed to be compatible with this FPGA design.

The selected foundation is HyperSquid3 SH-3 / SH7709S-compatible RTL, the native BSC, the Tang Nano 20K's 8 MiB SDR SDRAM, and a custom Windows CE 2.x-era BSP/OAL. Moving to ARM, MIPS or x86 would discard the CPU/MMU/peripheral work already integrated without removing the need for a target-specific BSP and valid CE image.

## Memory target

The Tang Nano 20K design exposes 8 MiB of SDR SDRAM. A custom CE image must be built for this actual memory map. Historical low-memory Windows CE handheld configurations show that CE was not inherently tied to 16 MiB, but this does not establish a minimum for every CE release and does not guarantee that an arbitrary NK.BIN will fit.

Current memory layout:

| Range | Purpose |
|---|---|
| `0xAC000000 .. 0xAC7EFFFF` | Maximum CE MSBIN load window (7 MiB + 960 KiB) |
| `0xAC7F0000 .. 0xAC7FFFFF` | Reserved boot workspace: result structure, SD state and stack |
| `0xAC800000` | Initial stack pointer; stack grows down into reserved SDRAM |

The loader restricts manifest RAM windows to the CE loadable range. The SD driver stores its small initialized/SDHC state word at `0xAC7F0020`; this avoids requiring a C runtime to clear `.bss` before the ROM calls the freestanding driver.

## CPU and platform foundation

- CPU: HyperSquid3 SH-3 / SH7709S-compatible RTL.
- MMU/TLB path: connected and enabled in the board top; standalone translation/protection regression exists.
- BSC: native SH7709S bus controller and SDRAM engine.
- RAM: 8 MiB board SDRAM, configured and tested by the generated startup ROM.
- Keyboard: RP2040 FPGA Companion USB HID keyboard mapped to the Jornada-style 8×16 matrix; a direct PS/2 Set-2 keyboard is also supported.
- Pointer: not connected in the current bring-up build. The RP2040 Companion is intentionally keyboard-only.
- Video: HDMI timing/test raster exists, but no guest-visible framebuffer or CE display driver is implemented yet.
- Storage: native microSD slot on the Tang Nano 20K, accessed by an SH-3 memory-mapped SPI host. The Companion is not involved in storage.

## Native microSD SPI host

The physical card slot uses the same pins as the author's Next186 Tang Nano 20K reference design. The Jornada repo checks this pin contract; the Next186 repo is used read-only and is not modified.

| Function | SH-3 BSC P2 alias | FPGA top signal | Package pin |
|---|---|---|---:|
| DATA | `0xA4000200` | `spi_mosi` / `spi_miso` | 82 / 84 |
| CONTROL | `0xA4000204` | `mmc_ncs` | 81 |
| STATUS | `0xA4000208` | — | — |
| DIVIDER | `0xA400020C` | `spi_clk` | 83 |
| DAT1/DAT2 pull-up control | — | `spi_pup[1:0]` | 80 / 85 |

Register behaviour:

| Offset | Access | Meaning |
|---:|---|---|
| `+0x00` DATA | write/read | Start one 8-bit SPI transfer / receive byte |
| `+0x04` CONTROL | write/read | Bit 0 controls CSn: 0 selected, 1 deselected |
| `+0x08` STATUS | read; write bit 1 to clear | Bit 0 BUSY; bit 1 overrun |
| `+0x0C` DIVIDER | write/read | SCK half-period divider; SCK = system clock / (2 × (divider + 1)) |

The hardware byte engine is mode 0, MSB first. MOSI is prepared while SCK is low, MISO is sampled on rising edges, and the card is deselected high with SCK low on reset. At the 64.8 MHz SH-3 clock, reset divider 95 gives 337.5 kHz for card identification (below the 400 kHz startup limit); the driver selects divider 2, or 10.8 MHz, after initialization.

The freestanding driver in `software/ce_bsp/sh7709_sdc.c` performs the SD SPI initialization sequence (CMD0, CMD8 where supported, CMD55/ACMD41, CMD58 and CMD16 for standard-capacity cards). It supports SD v1/v2 and SDHC cards, then provides bounded single-sector CMD17 reads and CMD24 writes. Multi-sector access is currently a caller-side loop. CRC is disabled for data transfers in SPI mode; the driver consumes the two card CRC bytes and checks the write data-response token and busy release.

The native RTL host has a standalone testbench for register operation, byte framing, mode-0 sampling and overrun handling. A separate host-side SD-card model exercises card initialization and single-sector read/write payloads. These tests do not replace testing with a physical card.

## Raw Windows CE boot image

The reset ROM validates SDRAM, calls the freestanding SH-3 loader, and then reads the boot image from the onboard microSD card. The image layout is deliberately simple and raw:

| LBA | Contents |
|---:|---|
| 0 | 512-byte `JCEBOOT1` manifest |
| 1 onward | Original Windows CE `NK.BIN` in B000FF/MSBIN format, padded to a sector boundary |

The packer validates the MSBIN records and creates the raw card image:

```sh
python3 tools/check_ce_image.py NK.BIN --ram-start 0xAC000000 --ram-size 0x7F0000
python3 tools/pack_ce_boot_image.py NK.BIN CEBOOT.img \
  --ram-start 0xAC000000 --ram-size 0x7F0000
```

**Write `CEBOOT.img` directly to the microSD card as a raw disk image. Do not copy the .img or NK.BIN file onto a FAT-formatted card.** The boot ROM reads LBA 0 directly and expects the manifest at the start of the card. The packer does not create a filesystem, install a bitstream or configure the FPGA.

The manifest contains its version, first MSBIN LBA, exact unpadded file size, loadable RAM start/size and an additive checksum. The loader checks the manifest, streams the MSBIN file from sectors, validates every record checksum and address bound, and returns the final entry point. A missing card, malformed manifest, SD timeout or invalid MSBIN parks the boot flow at the FAIL marker.

The MSBIN checker follows the documented B000FF/MSBIN container structure: signature, little-endian start/span values, address/length/checksum/data records and final execution-address record. It verifies the container, not the presence of a valid CE ROMHDR/TOC, SH-3 compatibility, a correct BSP/OAL or runtime memory demand. A stock Jornada OEM image must not be assumed to work.

## RP2040 FPGA Companion: keyboard only

The Companion SPI link is retained solely for USB HID keyboard events. The keyboard adapter maps make/release events into the SH7709/Jornada 8×16 keyboard matrix. It does not transfer disk sectors, images, files or mouse data.

| Signal | Package pin |
|---|---:|
| SPI CSn | 56 |
| SPI SCK | 54 |
| SPI MOSI | 41 |
| SPI MISO | 42 |
| SPI IRQn | 51 |

The Companion IRQ output is inactive in this build because no Companion-side storage request is made. SYS, OSD and SDC data are not used. Direct PS/2 Set-2 keyboard input remains available on pins 27/28 as a second keyboard path.

## Windows CE work still required

The hardware now has a native microSD boot path and a freestanding raw-sector loader, but that is not yet a working Windows CE handheld. Remaining items are:

1. Obtain or build a legally usable Windows CE 2.x SH-3 `NK.BIN` for this memory map and implement/validate its matching BSP/OAL.
2. Verify reset/startup assumptions, exception vectors, page tables, cache policy, timer and interrupt routing, and CE boot arguments.
3. Implement the CE-facing display/framebuffer driver. HDMI currently displays a test pattern, not a CE desktop.
4. Implement a CE keyboard driver for the matrix and a CE block-device/filesystem driver on top of the native microSD sector API.
5. Validate SD v1/v2/SDHC behaviour with physical cards, including timeout, absent-card, write-protect and write-error paths.
6. Run the complete Gowin synthesis/place-and-route flow, inspect timing/resource reports, program the board and repeat boot tests on the real hardware.
7. Boot a real CE image and exercise the shell, keyboard, display and storage.

A successful host test or Verilator lint result is not proof of a successful CE boot. No real CE NK.BIN has yet been booted, and physical FPGA operation remains unverified.

## References

- [Microsoft: first Windows CE Handheld PCs announced (November 19, 1996)](https://news.microsoft.com/source/1996/11/19/microsoft-announces-broad-availability-of-handheld-pcs-with-windows-ce/) — historical platform specifications and supported processor families.
- [SRecord MSBIN reference](https://srecord.sourceforge.net/reference-1.65.pdf) — B000FF/MSBIN record format.
- [HyperSquid3 SH-3 core](https://github.com/ika-musume/HS3) — synthesizable SH-3 RTL used by this project.
- [MiSTle FPGA Companion](https://github.com/MiSTle-Dev/FPGA-Companion) — RP2040 HID keyboard transport.
- [Next186 Tang Nano 20K reference](https://github.com/PaulStetsun/Next186-Tang-Nano-20K) — read-only physical pinout and SD-slot wiring reference.
