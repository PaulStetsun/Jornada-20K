# Reference hardware: HP Jornada 620LX

## Reference platform

The HP Jornada 620LX is the current **hardware and driver reference**, not a strict clone requirement. The selected project target is a custom compact SH-3 handheld with an 8 MiB board memory map. The 620LX is useful because it shares the SH7709 / SH-3 family with the existing RTL and provides public register/driver references. A StrongARM Jornada 720 would require a different CPU architecture.

- SH-3 / SH7709 at 75 MHz.
- 640×240 colour LCD, 256 colours.
- 16 MiB RAM in the commercial device.
- Hitachi HD64461 companion controller.
- Windows CE 2.0 / Handheld PC 2.0 generation.

The native 640×240 panel has an **8:3 aspect ratio**. HDMI currently shows a 640×480 test raster with the Jornada-sized region centred; it does not yet implement the CE framebuffer or LCD driver.

The Jornada 620LX has a 128-entry, 4-way TLB and a 16 KiB, 4-way unified cache. The imported HS3 core and project MMU model have matching high-level capacities, but this does not establish complete instruction-level or board-level compatibility.

## Hardware differences that remain

| Component | Jornada 620LX | Tang Nano 20K project |
|---|---|---|
| CPU | SH7709, 75 MHz | HS3 SH7709S-compatible RTL, 64.8 MHz reference clock |
| System RAM | 16 MiB | 8 MiB on-board SiP SDRAM |
| LCD | 640×240, 256 colours | HDMI 640×480 test raster |
| Video companion | HD64461 | Not yet implemented |
| Keyboard | 8×16 scanned matrix | Companion HID + direct PS/2 fallback mapped to matrix |
| Touch | SH7709 ADC channels 1/2 + PTH3 + SCPT axis select | Companion mouse mapped into the SH7709 ADC/touch model |
| Boot ROM | OEM Windows CE 2.0 ROM | Generated SH-3 BSC/SDRAM bring-up ROM; no CE image |

**Memory is not yet equivalent.** The Tang Nano 20K has 8 MiB available in this design; the Jornada 620LX has 16 MiB. An original CE image must not be assumed to work with half its physical RAM. The CE target needs an 8 MiB BSP/OAL configuration or additional RAM.

## HD64461 address map

The 620LX companion is the Hitachi HD64461 Windows CE Intelligent Peripheral Controller.

The public NetBSD/hpcsh hardware definitions identify these SH-3 P3-space windows:

| Window | SH-3 address | Size |
|---|---:|---:|
| HD64461 registers | 0xB0000000 | 32 MiB aperture |
| HD64461 framebuffer | 0xB2000000 | 32 MiB aperture |
| PC Card 1 memory | 0xB4000000 | 32 MiB |
| PC Card 0 memory / I/O | 0xB8000000 | 32 MiB each |

The 4 KiB register pages used by the platform are:

| Block | Address |
|---|---:|
| System | 0xB0000000 |
| LCD controller | 0xB0001000 |
| PCMCIA | 0xB0002000 |
| Audio | 0xB0003000 |
| GPIO | 0xB0004000 |
| Interrupt controller | 0xB0005000 |
| Timers | 0xB0006000 |
| IrDA | 0xB0007000 |
| UART | 0xB0008000 |

The LCD controller's register block includes framebuffer base, line offset, control, LCD data format, horizontal/vertical timing and CLUT access registers. The NetBSD driver allocates a 512 KiB framebuffer for the 620LX configuration. The FPGA build does **not** yet implement this aperture, HD64461 DMA or LCD scanout.

## SH7709 touch-panel ADC model

The Jornada 620LX touch driver uses the SH7709 on-chip ADC and GPIO/SCPT scan controls. The public NetBSD implementation identifies:

- PTH3 / PHDR bit 3 as pen-down.
- ADC channel 1 for Y and channel 2 for X.
- SCPT/SCPDR bit 5 as scan enable, bit 1 selects Y and bit 0 selects X.

The FPGA model is connected behind the BSC's area-1 P-bus decode. The P2 alias used by the platform driver is `0xA4000080–0xA400009F`.

| Register | Area-1 offset | Function |
|---|---:|---|
| ADDRAH / ADDRAL | 0x80 / 0x82 | ADC channel 0 |
| ADDRBH / ADDRBL | 0x84 / 0x86 | ADC channel 1 (Y) |
| ADDRCH / ADDRCL | 0x88 / 0x8A | ADC channel 2 (X) |
| ADDRDH / ADDRDL | 0x8C / 0x8E | ADC channel 3 |
| ADCSR | 0x90 | ADC status/control |
| ADCR | 0x92 | ADC trigger/scan control |

The model implements bounded single-channel conversions, 10-bit ADDRxH/L formatting, ADST/ADF/ADIE handling and an ADC interrupt request. It checks the live SCPT output/enable pins before returning Y or X. The Companion mouse supplies digital X/Y values; its left button drives PTH3. Unused ADC channels currently return zero.

This is an initial digital model, not an analog circuit simulation or a full SH7709 ADC implementation. It does not yet model panel impedance, settling noise or every ADC mode.

## SDRAM mapping

The SH7709 BSC contains a native SDRAM engine. The top-level pin adapter maps it to the Tang Nano 20K 32-bit SDRAM pins.

The currently selected mapping assumes:
- BSC AMX = 0111 (512K × 32 per bank; 2K rows × 256 columns × 4 banks).
- BSC area 3 configured as SDRAM.
- 32-bit SDRAM data bus.
- Lower SDRAM half selected.
- SH address A[12:2] drives SDRAM A[10:0].
- SH7709 BSC's multiplexed physical address pins A[14:13] drive SDRAM BA[1:0] for AMX=0111 / 32-bit mode. The adapter forces BA=00 for MRS, auto-refresh and precharge-all commands.

The SDRAM CLK pin is sampled from the BSC CKIO using the PLL's 180-degree phase output. The phase bridge gives the SDRAM setup margin relative to BSC address/command changes.

Standalone simulation tests verify the pin translation and relative clock edge placement. They do not initialise the physical SDRAM or prove read/write/refresh operation on the board.

## Windows CE boot requirements

The current RTL is a platform bring-up stage, not a Windows CE bootable image. Remaining work:

1. Validate SH7709 CPU/CP15/MMU, exceptions, BSC reset/configuration, ROM wait states and SDRAM timing against the actual board.
2. Add a memory-backed boot path and a loader for a user-supplied ROM or test firmware.
3. Implement the HD64461 system, LCDC, GPIO, interrupt, timer, UART, audio and PC Card registers needed by the 620LX platform.
4. Implement framebuffer memory, CPU-visible LCD registers and video DMA/scanout at 640×240, then route the guest framebuffer to HDMI.
5. Test the Companion keyboard matrix and mouse-to-ADC/PTH3 path with a real CE touch/keyboard driver. The ADC model currently covers only the single-channel touch sequence.
6. Build or obtain a lawful SH-3 Windows CE 2.x image and BSP/OAL for this custom 8 MiB memory map. A 620LX OEM ROM may be used only as a later compatibility experiment; its original 16 MiB assumptions and HD64461 dependencies must be addressed.

The current area-0 boot ROM configures BSC/refresh/SDRAM mode, checks selected SDRAM addresses and parks at PASS/FAIL. It is a memory bring-up program, **not a Windows CE boot image**.

## Public technical references

- NetBSD/hpcsh supported-device table: https://wiki.netbsd.org/ports/hpcsh/hpcsh_support_status/
- Jornada 620LX NetBSD installation notes: https://wiki.netbsd.org/tutorials/how_to_install_netbsd_on_hpcsh/
- Jornada 620LX boot report and machine dmesg: https://netbsd.name/?p=544
- NetBSD HD64461 register map: https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/hd64461/hd64461reg.h
- NetBSD HD64461 LCD controller registers: https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/hd64461/hd64461videoreg.h
- NetBSD 620LX LCD power/contrast implementation: https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/j6x0lcd.c
- NetBSD 620LX touch-panel implementation: https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/j6x0tp.c
