# Native target: HP Jornada 620LX

## Selected platform

The project targets the **HP Jornada 620LX**, not the StrongARM Jornada 720.

Why this target:
- SH-3 / SH7709 at 75 MHz.
- 640×240 colour LCD, 256 colours.
- 16 MiB RAM in the commercial device.
- Hitachi HD64461 companion controller.
- Windows CE 2.0 / Handheld PC 2.0 generation.

This matches the SH7709 architecture implemented by the imported HyperSquid3 (HS3) CPU far more closely than the Jornada 720's StrongARM SA-1110.

The native 640×240 panel has an **8:3 aspect ratio**. It is deliberately chosen as the hardware compatibility target, not as a 16:9 display. A separate 16:9 physical panel or output mode would need scaling policy and, for a native guest mode, a matching CE display driver.

The Jornada 620LX has a 128-entry, 4-way TLB and a 16 KiB, 4-way unified cache. The HS3 core has a 16 KiB, 4-way unified cache; the project MMU model has 128 TLB entries (32 sets × 4 ways). This is a good architectural match, but does not by itself establish instruction-level or board-level compatibility.

## Hardware differences that remain

| Component | Jornada 620LX | Tang Nano 20K project |
|---|---|---|
| CPU | SH7709, 75 MHz | HS3 SH7709S-compatible RTL, currently 64.8 MHz reference clock |
| System RAM | 16 MiB | 8 MiB on-board SiP SDRAM |
| LCD | 640×240, 256 colours | HDMI 640×480 test raster; Jornada-sized area is centred |
| Video companion | HD64461 | Not yet implemented |
| Touch | SH7709 ADC + GPIO/interrupt logic | RP2040 Companion mouse -> logical pen coordinates |
| Boot ROM | OEM Windows CE 2.0 ROM | No CE ROM attached; current SoC top has a temporary NOP read stub |

**Memory is not yet equivalent.** The Tang Nano 20K has 8 MiB available in the existing reference design. The Jornada 620LX uses 16 MiB. A CE image for the original machine must not be assumed to work with half its physical RAM. The next software milestone must either use a custom CE 2.0 BSP configured for an 8 MiB physical map, or the board must gain additional RAM.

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

The LCD controller's register block includes framebuffer base, line offset, control, LCD data format, horizontal/vertical timing, and CLUT access registers. The frame buffer is not a small register window: the NetBSD driver obtains a 512 KiB frame-buffer size for the 620LX configuration. The current FPGA build does **not** yet implement this aperture or HD64461 DMA/LCD scanout.

## SDRAM mapping

The SH7709 BSC already contains a native SDRAM engine. The top-level pin adapter maps that engine to the Tang Nano 20K 32-bit SDRAM pins.

The currently selected mapping assumes:
- BSC AMX = 0111 (512K × 32 per bank; 2K rows × 256 columns × 4 banks).
- BSC area 3 configured as SDRAM.
- 32-bit SDRAM data bus.
- Lower SDRAM half selected.
- SH address A[12:2] drives SDRAM A[10:0].
- SH7709 BSC's *multiplexed physical address pins* A[14:13] drive SDRAM BA[1:0] for AMX=0111 / 32-bit mode. The BSC internally derives and holds these bank bits through row/column phases. The adapter forces BA=00 for MRS, auto-refresh and precharge-all commands.

The SDRAM CLK pin is not driven directly by BSC CKIO. The board PLL's 180-degree phase output samples CKIO in `jornada_sh7709s_sdram_clock`, then drives the SDRAM clock pin. At the current 64.8 MHz core frequency this is a 7.716 ns delay, one quarter of the 32.4 MHz CKIO period. The purpose is to give the external SDRAM setup time after the BSC address/command outputs change.

The pin mapping and phase bridge have standalone simulation tests. These verify the RTL mapping and relative clock edge placement only; they do not initialise the BSC, initialise the physical SDRAM, or prove read/write operation on the board.

## Windows CE boot requirements

To boot an original 620LX ROM, the following is still required:

1. Exact SH7709 CPU, CP15, MMU/TLB and exception behavior. The MMU path is now integrated as an optional core feature and enabled by the Jornada board top.
2. BSC reset/configuration, including ROM wait states and SDRAM configuration/timing.
3. HD64461 system, LCDC, GPIO, interrupt, timer, UART, audio and PC Card registers.
4. Framebuffer storage and LCD scanout at 640×240 with the expected colour modes.
5. Keyboard input: PS/2 Set-2 receiver on Tang Nano pins 27/28, translated to the Jornada 620LX 8×16 PFC matrix scanned by the SH7709 (PTD/PTE drive, PTC/PTF sense). Common alphanumeric keys, modifiers, function keys and keypad keys are mapped; extended E0 keys and host LED commands are not implemented yet.
6. Mouse input: MiSTle FPGA Companion USB HID packets over SPI are currently converted into logical pen coordinates for the HDMI test image. This is not yet the native HD64461/ADC touch path.
7. SH7709 ADC and remaining board-specific interrupt wiring.
8. A legal, user-supplied 620LX ROM image or a separately built Windows CE BSP/OAL, plus a boot path that matches this hardware.

The board top now serves a generated area-0 SH-3 boot ROM. It writes BSC configuration registers, enables periodic refresh, issues an SDRAM MRS command, waits through the startup refresh interval, and checks selected row/bank/top-of-memory locations. It then parks at 0x7F0 (PASS) or 0x7F8 (FAIL); LEDs 0 and 1 latch those states. The program is a memory bring-up test, **not a Windows CE boot image**. CI verifies assembly, generated ROM words and RTL integration, but only a physical board test can prove the SDRAM timing and memory interface.

## Public technical references

- NetBSD/hpcsh supported-device table: https://wiki.netbsd.org/ports/hpcsh/hpcsh_support_status/
- Jornada 620LX NetBSD installation notes: https://wiki.netbsd.org/tutorials/how_to_install_netbsd_on_hpcsh/
- Jornada 620LX boot report and machine dmesg: https://netbsd.name/?p=544
- NetBSD HD64461 register map: https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/hd64461/hd64461reg.h
- NetBSD HD64461 LCD controller registers: https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/hd64461/hd64461videoreg.h
- NetBSD 620LX LCD power/contrast implementation: https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/j6x0lcd.c
- NetBSD 620LX touch-panel implementation: https://github.com/NetBSD/src/blob/trunk/sys/arch/hpcsh/dev/j6x0tp.c
