# Windows CE target profile: compact SH-3 handheld

## Target decision

The project is **not locked to an exact HP Jornada 620LX replica**. The 620LX is the current SH-3/SH7709 peripheral reference because the repository already contains a synthesizable SH-3 system and several useful Jornada-compatible input models. The intended OS target is a **custom compact SH-3 Handheld PC profile** with a Windows CE 2.x-era BSP/OAL.

This keeps the design aligned with the user's Tang Nano 20K board and the existing HyperSquid3 SH-3 RTL. Moving to ARM, MIPS or x86 would discard a substantial working CPU/system foundation without solving the harder Windows CE boot requirements: a target-specific startup path, memory map, interrupt controller, drivers and a valid CE image are still needed on every architecture.

## Why 8 MiB is a valid design target

The Tang Nano 20K board exposes 8 MiB of SDR SDRAM in this design. The reference Jornada 620LX has 16 MiB, but this is not a reason to abandon the board or the SH-3 core.

Microsoft's November 19, 1996 Handheld PC launch announcement described early Windows CE handheld configurations with base memory as low as 2 MiB and listed SH-3 among the processor platforms. That is historical evidence that a compact CE handheld was not inherently tied to a 16 MiB RAM configuration; it is **not** a blanket RAM minimum for every CE release or a guarantee that an OEM image fits in 8 MiB.

The chosen engineering target is therefore:

- 8 MiB physical SDRAM, as fitted to the Tang Nano 20K.
- A custom Windows CE 2.x image configured for this board's memory map.
- No expectation that an unmodified Jornada 620LX OEM ROM (built for a 16 MiB device) will boot unchanged.
- No dependence on 1:1 Jornada hardware reproduction; only the parts required by the custom BSP need to be implemented.

## CPU and existing foundation

- CPU: HyperSquid3 SH-3 / SH7709S-compatible RTL.
- MMU/TLB path: connected and enabled in the current board top; standalone MMU/TLB regression exists.
- BSC: native SH7709S bus controller and SDRAM engine.
- Memory: 8 MiB board SDRAM; the boot ROM currently initialises and tests selected memory addresses.
- Keyboard: USB HID through the RP2040 FPGA Companion mapped to the 8×16 Jornada-style matrix; direct PS/2 Set-2 is a second input path.
- Pointer: Companion mouse translated to SH7709 ADC channels and pen-down input.
- Video: HDMI timing works as a test raster. There is no guest-visible framebuffer or CE display driver yet.
- Storage: a Companion SDC target is now exposed to SH-3 as a memory-mapped sector device; see below.

## Companion SDC sector interface

The BSC decodes a project-specific area-1 P-bus aperture. Its P2 alias is:

`0xA4000200 .. 0xA400021F`

| Offset | Register | Meaning |
|---:|---|---|
| 0x00 | CMD / STATUS | write 1 = request read sector, 2 = request write sector, 3 = clear/reset controller |
| 0x04 | DRIVE | bit 0 selects secondary image |
| 0x08 | LBA0 | LBA bits 7:0 |
| 0x0C | LBA1 | LBA bits 15:8 |
| 0x10 | LBA2 | LBA bits 23:16 |
| 0x14 | LBA3 | LBA bits 31:24 |
| 0x18 | SECTOR_COUNT | sector count |
| 0x1C | DATA | byte/word/long FIFO access to the 512-byte sector buffer |

The sector buffer uses four Gowin 256×8 single-port BSRAM banks. The BSC provides an additional wait cycle for the synchronous BSRAM read path. The Companion protocol exchanges 512-byte payloads over its SPI target 3. The register controller and sector data path have a dedicated RTL testbench.

The low-level freestanding SH-3 driver is in `software/ce_bsp/sh7709_sdc.c`. It provides bounded-wait one-sector read/write calls and drive selection; the caller loops for multi-sector I/O. The hardware `SECTOR_COUNT` register is presently advisory and only one sector is transferred per command.

This does **not** mean the onboard microSD electrical SPI host is implemented. The Tang Nano 20K onboard SD socket pins remain safely parked. The Companion firmware, CE block-device wrapper and end-to-end media/filesystem tests are still required.

## Inspecting a candidate Windows CE image

Before attempting a boot, validate the Windows CE `.BIN` container:

```sh
python3 tools/check_ce_image.py NK.BIN
python3 tools/check_ce_image.py NK.BIN --json
```

The checker validates the optional `B000FF\\n` signature/header, the little-endian image address span, every data-record boundary and additive byte checksum, and the mandatory final execution-address record. It can also check all records against a memory window once the CE BSP's actual load addresses are known:

```sh
python3 tools/check_ce_image.py NK.BIN --ram-start 0xAC000000 --ram-size 0x7F0000
```

That address window is the current SH-3 Area-3 P2 SDRAM alias; use it only when the image/BSP is configured for that alias. Do not infer the CE image's expected load addresses from the FPGA's physical SDRAM size alone. The checker deliberately does not claim that a structurally valid file contains a valid CE ROMHDR/TOC, supports SH-3, fits the kernel's runtime allocations, or matches this board's OAL.

The format parser follows the published SRecord description of the Windows CE MSBIN container: `B000FF\\n`, little-endian start/span fields, address/length/checksum/data records, and a final entry-point record. <https://srecord.sourceforge.net/reference-1.65.pdf>

### Building a raw CEBOOT image

After the image passes validation, package it for the Companion block-image backend:

```sh
python3 tools/pack_ce_boot_image.py NK.BIN CEBOOT.img \
  --ram-start 0xAC000000 --ram-size 0x7F0000
```

The resulting raw image has a fixed layout:

| LBA | Contents |
|---:|---|
| 0 | 512-byte `JCEBOOT1` manifest |
| 1 onward | Original `NK.BIN` bytes, padded with zeroes to a sector boundary |

The manifest stores its version, first image LBA, exact unpadded `NK.BIN` byte length, target RAM start/size and an additive checksum over the manifest fields. The target code in `ce_boot_manifest.c` validates this sector; `sh7709_load_ce_msbin_from_manifest()` then reads the image through the Companion SDC driver, checks the MSBIN records and returns the entry point. It accepts only a RAM window inside `0xAC000000..0xAC7EFFFF`; the top 64 KiB (`0xAC7F0000..0xAC7FFFFF`) is reserved for the loader stack and handoff result. The packer command must therefore use `--ram-size 0x7F0000`, not the full 8 MiB.

This raw `.img` must be exposed by the RP2040 FPGA Companion as drive A. It is **not** a FAT filesystem, not an image for the Tang Nano's unimplemented onboard SD controller, and not an FPGA bitstream.

**Boot-chain status:** the reset ROM now hands off to the second stage after SDRAM validation. The second stage calls `sh7709_load_ce_msbin_from_manifest()`, which reads the manifest, streams the image, validates record checksums and bounds, then jumps to the MSBIN entry point. A missing Companion image or any loader error parks at the FAIL marker. CI is being used to verify that the enlarged ROM links and that its generated handoff instructions pass simulation. A real CE kernel/BSP image has not yet been supplied or booted, and Gowin place-and-route plus physical board testing remain outstanding.

### Loader source and tests

- `software/ce_bsp/ce_msbin_loader.c` — sector-streaming B000FF parser and RAM writer callback.
- `software/ce_bsp/ce_boot_manifest.c` — sector-zero manifest validation.
- `software/ce_bsp/sh7709_msbin_loader.c` — connects the parser to the SH-3 Companion SDC sector driver and restricts the manifest RAM window to on-board SDRAM.
- `tests/test_ce_msbin_loader.c` — host test with a record header crossing the 512-byte sector boundary, bad checksum, undersized RAM, read error and truncated file.
- `tests/test_ce_boot_manifest.c` and `tests/test_pack_ce_boot_image.py` — manifest integrity and packer tests.

## Windows CE work still required

The ROM and sector-streaming loader now form a boot path, but a valid Windows CE image also requires a matching target BSP/OAL. Remaining work:

1. Produce or obtain a legally usable Windows CE 2.x SH-3 `NK.BIN` built for this board's actual Area-3 RAM map and startup address.
2. Finish and validate the BSP/OAL: reset/startup assumptions, page tables, cache policy, exception vectors, kernel relocation, timer/interrupt setup and any required boot arguments.
3. Implement the CE-facing display path. HDMI timing currently outputs a test pattern; guest-visible framebuffer storage, scanout and a CE display driver are not implemented.
4. Write CE keyboard, pointer/touch and block-device drivers for the existing matrix/ADC and Companion SDC interfaces. The hardware adapters and raw sector transport are not themselves CE drivers.
5. Verify the Companion firmware's raw-image drive-A protocol end to end, including absent-media, timeout, short-transfer and write-protect cases.
6. Boot a real image, then run kernel/user-mode smoke tests and exercise the shell, input, display and storage.
7. Run Gowin synthesis/place-and-route, inspect timing and resource reports, program the FPGA and repeat the boot tests on physical hardware.

A stock 620LX image is a useful compatibility experiment only after its reset, ROM, memory map and peripherals are reproduced. It is not the selected path for the 8 MiB compact target.

## Next186-compatible board pinout

The Tang Nano 20K pin assignments are kept identical to `Next186-Tang-Nano-20K`. `tools/check_gowin_project.py` enforces this map in CI.

| Function | Top-level signal(s) | Package pin(s) |
|---|---|---:|
| 27 MHz input | `clk27M` | 4 |
| Buttons | `BTN[0:1]` | 88, 87 |
| PS/2 keyboard | `ps2_kb_clk`, `ps2_kb_dat` | 27, 28 |
| Companion SPI | `mcu_spi_csn`, `mcu_spi_sck`, `mcu_spi_mosi`, `mcu_spi_miso`, `mcu_spi_irq` | 56, 54, 41, 42, 51 |
| On-board SD socket | `mmc_ncs`, `spi_clk`, `spi_mosi`, `spi_miso` | 81, 83, 82, 84 |
| SD pull-up control | `spi_pup[0:1]` | 80, 85 |
| UART | `usart_tx`, `usart_rx` | 69, 70 |
| 1-bit stereo audio | `sigma_l`, `sigma_r` | 29, 30 |
| HDMI clock pair | `tmds_clk_p` | 33, 34 |
| HDMI data pair 0 | `tmds_d_p[0]` | 35, 36 |
| HDMI data pair 1 | `tmds_d_p[1]` | 37, 38 |
| HDMI data pair 2 | `tmds_d_p[2]` | 39, 40 |
| LEDs | `LED[5:0]` | 20, 19, 18, 17, 16, 15 |

The Companion SPI interface is active. The onboard SD socket, UART and audio ports are currently held in safe idle states; their pin identity is preserved, but their guest-facing controllers/drivers are not yet implemented.

## References

- [Microsoft: first Windows CE Handheld PCs announced (November 19, 1996)](https://news.microsoft.com/source/1996/11/19/microsoft-announces-broad-availability-of-handheld-pcs-with-windows-ce/) — historical platform specifications and supported processor families.
- [HyperSquid3 SH-3 core](https://github.com/ika-musume/HS3) — synthesizable SH-3 RTL used by this project.
- [MiSTle FPGA Companion](https://github.com/MiSTle-Dev/FPGA-Companion) — RP2040 host/FPGA protocol.
- [Next186 Tang Nano 20K reference](https://github.com/PaulStetsun/Next186-Tang-Nano-20K) — physical board pinout and Companion SDC protocol reference.
- [620LX-specific platform notes](PLATFORM_620LX.md) — Jornada 620LX hardware, touch ADC and HD64461 register reference.
