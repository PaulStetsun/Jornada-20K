# WinCE-SH3-Tang-Nano-20K (Jornada-20K) — Native Hitachi SH-3 Windows CE 4.20 PC on Sipeed Tang Nano 20K

[![FPGA](https://img.shields.io/badge/FPGA-Gowin_GW2AR--LV18QN88C8/I7-blue)](https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html)
[![CPU](https://img.shields.io/badge/CPU-Hitachi_SH7709S_(SH--3)_@_24.75_MHz-success)](#1-clock-architecture--cpu-performance-tuning-2475-mhz--rsp_pair)
[![OS](https://img.shields.io/badge/OS-Windows_CE_.NET_4.20_(SH--3)_&_NetBSD%2Fhpcsh-0078D7)](#-hardware--software-gallery)
[![Memory](https://img.shields.io/badge/RAM-8_MB_SDR_SDRAM_(7.5_MB_+_512_KB_VRAM)-orange)](#2-32-bit-sdr-sdram-arbiter-16-entry-write-buffer--read4-burst)
[![Video](https://img.shields.io/badge/Video-HDMI_720p60_(640x360_16bpp_+_HW_XP_Cursors)-purple)](#3-hd64461-lcdc-native-169-720p60-hdmi--hardware-windows-xp-cursors)
[![Storage](https://img.shields.io/badge/Storage-MicroSD_FAT16%2FFAT32_(%5CStorage_Card%5C_+_Hive_Registry)-teal)](#step-2-prepare-the-microsd-card-wincebin)
[![Input](https://img.shields.io/badge/Input-USB_HID_(RP2040_FPGA_Companion)_&_PS%2F2-brightgreen)](#step-3-connect-a-usb-keyboard--mouse-via-mistle-fpga-companion)

A complete, hardware-verified **Hitachi SH7709S (SuperH SH-3) + HD64461** handheld-PC SoC inspired by the **HP Jornada 620LX / 680 / 690**, running **Microsoft Windows CE .NET 4.20 (SH-3)** natively on the **Sipeed Tang Nano 20K** (`GW2AR-LV18QN88C8/I7`)!

This is **not** a software emulator or Linux container — the **32-bit SH-3 CPU**, **128-entry BSRAM MMU/TLB**, **16 KB 4-way unified cache**, **HD64461 companion controller**, **720p60 HDMI framebuffer with dynamic 32×32 Windows XP hardware cursors**, **32-bit SDR SDRAM arbiter**, and **MicroSD SPI controller** execute as native RTL inside a single \$20 Gowin FPGA.

🌐 **Project Showcase Page:** [https://paulstetsun.github.io/WinCE-SH3-Tang-Nano-20K/](https://paulstetsun.github.io/WinCE-SH3-Tang-Nano-20K/)

**Quick Navigation:**
[📸 Hardware & Software Gallery](#-hardware--software-gallery) • [🙏 Upstream Credits](#-acknowledgements--upstream-projects) • [🚀 Step-by-Step Setup Guide](#-beginners-step-by-step-quick-start-guide) • [🔌 RP2040 Companion Wiring](#step-3-connect-a-usb-keyboard--mouse-via-mistle-fpga-companion) • [💾 MicroSD & Persistent Hive Registry](#-microsd-storage-card--persistent-hive-based-registry) • [🧠 Architecture Diagram](#-system-architecture) • [📊 FPGA Resource Usage](#-fpga-resource-utilization-gw2ar-lv18qn88c8i7) • [🛠️ Full Technical Changelog](#️-complete-technical-changelog) • [📌 Pinout](#-complete-tang-nano-20k-pinout-constraintsjornada_20kcst) • [🔨 Build from Source](#-building-from-source)

---

## 📸 Hardware & Software Gallery

| Microsoft Windows CE .NET 4.20 Desktop (720p60 HDMI) | Live MicroSD Card (`\Storage Card\` via `j20k_sd.dll`) |
| :---: | :---: |
| [![Windows CE Desktop](images/wince_desktop.jpg)](images/wince_desktop.jpg)<br>***Microsoft Windows CE .NET 4.20 (SH-3)** running natively in widescreen 16:9 (`640×360×16bpp` scaled 2×2 to `1280×720@60` HDMI) with XP skin, WordPad, Calculator, Task Manager, and hardware 32×32 XP cursor.* | [![Storage Card Explorer](images/storage_card.jpg)](images/storage_card.jpg)<br>*Explorer browsing the physical 32 GB MicroSDHC card mounted as **`\Storage Card\`** — full FAT16/FAT32 read/write persistence and direct `.exe` launching.* |
| **System Properties (`Windows CE .NET 4.20 Build 1088`)** | **Memory Manager (`3.3 MB` Program Memory Split)** |
| [![System Properties](images/system_properties.jpg)](images/system_properties.jpg)<br>*Native **SH-3** kernel (`Build 1088`) reporting `3588 KB` free RAM after booting the full 59-module compressed desktop image.* | [![Memory Properties](images/memory_properties.jpg)](images/memory_properties.jpg)<br>*Tuned `FSRAMPERCENT` split (`280 KB` Storage / `3308 KB` Program Memory) for smooth multitasking across WordPad, Explorer, CMD, and games.* |
| **Control Panel (Persistent Hive-Based Registry)** | ***FreeCell* Running Natively on 16:9 HDMI** |
| [![Control Panel](images/control_panel.jpg)](images/control_panel.jpg)<br>*Full **Control Panel** (`Display`, `Keyboard`, `Mouse`, `Owner`, `Password`, `Regional Settings`, `System`) — changes save permanently to `\Storage Card\Documents and Settings\system.hv`.* | [![FreeCell on WinCE](images/freecell.jpg)](images/freecell.jpg)<br>***FreeCell** (plus **Solitaire**, **WordPad**, **CMD**, **Calculator**, and **Task Manager**) running artifact-free with dynamic hardware XP cursors.* |
| **Hardware Test Rig (Tang Nano 20K + RP2040 Companion)** | |
| [![Hardware Setup](images/hardware_setup.jpg)](images/hardware_setup.jpg)<br>*Same 5-wire **Tang Nano 20K + Raspberry Pi Pico** carrier board used for [Next186-Tang-Nano-20K](https://github.com/PaulStetsun/Next186-Tang-Nano-20K) — 100% pin-compatible!* | |

---

> [!WARNING]
> ### 🤖 AI-Assisted Hardware & BSP Bring-Up Disclaimer
> Like my sister project [Next186-Tang-Nano-20K](https://github.com/PaulStetsun/Next186-Tang-Nano-20K), **Jornada-20K** was brought up from an unbooted RTL skeleton to a full, hardware-verified **Windows CE .NET 4.20 SH-3** desktop computer through iterative hardware debugging on a real Tang Nano 20K with AI assistance (fixing SH-3 pipeline/MMU edge cases, 32-bit SDRAM burst timing, 720p TMDS pipelining, hardware Windows XP sprite cursors, RP2040 USB HID decoding, and writing the custom Windows CE 4.20 OAL/display/input/MicroSD BSP). Pull requests and code reviews from experienced FPGA and Windows CE developers are very welcome!

---

## 🙏 Acknowledgements & Upstream Projects

| Project / Component | Author / Maintainer | Links & Documentation |
| :--- | :--- | :--- |
| **HyperSquid3 (`HS3`) SH-3 CPU Core** | **[@ika-musume](https://github.com/ika-musume)** | • [📦 GitHub: `ika-musume/HS3`](https://github.com/ika-musume/HS3) *(retained BSD license under `rtl/cpu/hs3/`)* |
| **MiSTle FPGA Companion**<br>*(USB Keyboard & Mouse over SPI)* | **Till Harbaum & MiSTle-Dev** | • [📦 GitHub: `MiSTle-Dev/FPGA-Companion`](https://github.com/MiSTle-Dev/FPGA-Companion)<br>• [📥 Official Pre-Built Firmware Releases](https://github.com/MiSTle-Dev/FPGA-Companion/releases) |
| **Tang Nano 20K SDR SDRAM & Reference** | **nand2mario & Sipeed** | • [📦 GitHub: `nand2mario/sdram-tang-nano-20k`](https://github.com/nand2mario/sdram-tang-nano-20k)<br>• [📦 GitHub: `nand2mario/nestang`](https://github.com/nand2mario/nestang) |
| **SimpleVOut (SVO) TMDS Encoder** | **Clifford Wolf** | • ISC-licensed HDMI TMDS encoder (`rtl/vendor/hdmi/svo_tmds.v`, pipelined for 74.25 MHz) |
| **Next186-Tang-Nano-20K**<br>*(Pin-compatible sister project)* | **Paul Stetsun** | • [📦 GitHub: `PaulStetsun/Next186-Tang-Nano-20K`](https://github.com/PaulStetsun/Next186-Tang-Nano-20K) |

---

## 🚀 Beginner's Step-by-Step Quick Start Guide

You do **not** need to compile Verilog to flash the FPGA core. Ready-to-use open-source files are available in **GitHub Releases** and in this repository:
- **FPGA Bitstream (Turbo `24.75 MHz` + `rsp_pair` + `READ4`):** [`release/Jornada_20K.fs`](release/Jornada_20K.fs) (also [`impl/pnr/Jornada_20K.fs`](impl/pnr/Jornada_20K.fs))
- **Raspberry Pi Pico Companion Firmware:** [`fpga_companion.uf2`](fpga_companion.uf2)
- **Open-Source Windows CE 4.20 BSP & Build Scripts:** [`wince_bsp/`](wince_bsp/) (`ddi_flat.cpp`, `j20k_input.c`, `j20k_sd.c`, `calc.c`, `taskmgr.c`, `cfw.c`, `config.bib`, `platform.reg`, `make_wince_bin.ps1`)
- **Platform Builder 4.20 Rebuild Guide:** [`WINCE42_BUILD_GUIDE.md`](WINCE42_BUILD_GUIDE.md)

> [!NOTE]
> **Copyright & OS Image Notice:** To keep this repository 100% open-source and license-safe (just like [`Next186-Tang-Nano-20K`](https://github.com/PaulStetsun/Next186-Tang-Nano-20K)), **no proprietary Microsoft Windows CE binaries (`WINCE.BIN`) are distributed here**. You can build your own `WINCE.BIN` from the included open-source BSP ([`wince_bsp/`](wince_bsp/) + [`WINCE42_BUILD_GUIDE.md`](WINCE42_BUILD_GUIDE.md)) using Microsoft Windows CE Platform Builder 4.20, or boot open-source **NetBSD/hpcsh** (`tools/make_netbsd_bin.py`).

---

### Step 1: Flash the FPGA Bitstream to Tang Nano 20K

Connect your **Sipeed Tang Nano 20K** via USB-C and flash [`impl/pnr/Jornada_20K.fs`](impl/pnr/Jornada_20K.fs) to onboard SPI Flash so it boots automatically on power-up:

#### Option 1A: One-Click Windows Script (`flash_fpga.bat`)
Double-click [`flash_fpga.bat`](flash_fpga.bat) (uses Gowin EDA Programmer CLI `--run 8` for permanent External SPI Flash).

#### Option 1B: Using `openFPGALoader` (Windows / Linux / macOS)
```bash
# Write permanently to onboard SPI Flash:
openFPGALoader -b tangnano20k -f release/Jornada_20K.fs

# Or load temporarily into FPGA SRAM:
openFPGALoader -b tangnano20k release/Jornada_20K.fs
```

---

### Step 2: Prepare the MicroSD Card (`WINCE.BIN`)

Unlike raw-disk DOS images, **Jornada-20K's internal 4 KB SH-3 Boot ROM includes a native FAT16 filesystem loader**!
1. Format any MicroSD / MicroSDHC card (up to 32 GB) with a **FAT16 partition** *(Tip: if you already use the `FDOS-128M.img` card from `Next186-Tang-Nano-20K`, you can literally drop `WINCE.BIN` onto that exact same SD card — both cores coexist peacefully on one card!)*.
2. Copy your built `WINCE.BIN` (built with [`wince_bsp/`](wince_bsp/) in Platform Builder 4.20) or `NETBSD.BIN` (`tools/make_netbsd_bin.py`) to the root directory of the MicroSD card.
3. Insert the MicroSD card into the Tang Nano 20K slot and power on.

> [!IMPORTANT]
> **⏱️ Normal Boot Time (~40–50 seconds) — Don't Be Alarmed by the Boot ROM Debug Screen!**
> Right after power-on, you will first see a **teal/blue Boot ROM diagnostic window with colored status bars** (SDRAM & MicroSD self-test). **This is completely normal — the board is not frozen!**
> - **~30–35 seconds:** The 4 KB SH-3 Boot ROM streams the 4 MB `WINCE.BIN` from the MicroSD card into SDRAM over SPI (`3.1 MHz`).
> - **~10–15 seconds:** Windows CE initializes the `\Storage Card\` driver, loads the persistent Hive-Based Registry (`system.hv` / `user.hv`), and draws the full 16:9 720p60 desktop.
> - Once booted, Windows CE automatically mounts the same MicroSD card as **`\Storage Card\`**!

> **Optional UART Debug Console (`115200 8N1`):** Connect to the Tang Nano 20K's onboard USB-Serial COM port to watch live boot logs (`J20K`, `OEMInit`, `[J20K_SD] Ready`, `[DDI_FLAT]`, `[J20K_INPUT] Ready`). Sending `?` at any time prints the non-intrusive live hardware CPU probe `@PC:EXPEVT:TEA`.

---

### Step 3: Connect a USB Keyboard & Mouse (via MiSTle FPGA Companion)

Jornada-20K uses the **exact same 5-wire MiSTle FPGA Companion pinout** as [`Next186-Tang-Nano-20K`](https://github.com/PaulStetsun/Next186-Tang-Nano-20K). If you already built a Raspberry Pi Pico carrier board for Next186, just flash `Jornada_20K.fs` and plug it right in!

#### 1. Supported Companion Boards & Firmware
| Companion MCU Board | Pre-Built Firmware / Source | How to Flash |
| :--- | :--- | :--- |
| **Raspberry Pi Pico / Pico W / Pico 2** (`RP2040` / `RP2350`)<br>*(Recommended)* | • **Included:** [`fpga_companion.uf2`](fpga_companion.uf2)<br>• **Official:** [FPGA-Companion Releases](https://github.com/MiSTle-Dev/FPGA-Companion/releases) | Hold **BOOTSEL** while plugging Pico into USB, then copy `fpga_companion.uf2` to `RPI-RP2`. |
| **Waveshare RP2040-Zero** | • [Official Releases](https://github.com/MiSTle-Dev/FPGA-Companion/releases) (`ws2040zero`) | Hold **BOOT** while plugging into USB-C, copy `.uf2` to `RPI-RP2`. |
| **Sipeed M0S Dock (`BL616`)** | • [Official Releases](https://github.com/MiSTle-Dev/FPGA-Companion/releases) | Hold **BOOT** and flash via `BLFlashCube`. |
| **ESP32-S2 / ESP32-S3** | • [Source (`src/esp32`)](https://github.com/MiSTle-Dev/FPGA-Companion/tree/main/src/esp32) | Build & flash via ESP-IDF (`idf.py flash`). |

#### 2. Exact Pin-to-Pin Wiring Table (Tang Nano 20K ↔ Companion Board)
| Signal | Direction | **Tang Nano 20K Pin** | **Raspberry Pi Pico / Pico 2** | **Waveshare RP2040-Zero** | **Sipeed M0S Dock (BL616)** | **ESP32-S2 / ESP32-S3** |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`mcu_spi_csn`** | MCU → FPGA | **Pin 56** | **GP17** *(Phys. Pin 22)* | **GP5** | **GPIO 12** | **GPIO 10** |
| **`mcu_spi_sck`** | MCU → FPGA | **Pin 54** | **GP18** *(Phys. Pin 24)* | **GP6** | **GPIO 13** | **GPIO 12** |
| **`mcu_spi_mosi`** | MCU → FPGA | **Pin 41** | **GP19** *(Phys. Pin 25)* | **GP7** | **GPIO 11** | **GPIO 11** |
| **`mcu_spi_miso`** | FPGA → MCU | **Pin 42** | **GP16** *(Phys. Pin 21)* | **GP4** | **GPIO 10** | **GPIO 13** |
| **`mcu_spi_irq`** | FPGA → MCU | **Pin 51** | **GP22** *(Phys. Pin 29)* | **GP8** | **GPIO 14** | **GPIO 14** |
| **`GND`** | Common | **GND** | **GND** *(Phys. Pin 23/28)* | **GND** | **GND** | **GND** |
| **`5V` (Optional)** | Power | **5V** | **VBUS / VSYS** | **5V** | **5V** | **5V** |

> **Raspberry Pi Pico USB Host Port:** Standard `fpga_companion.uf2` (`CFG_TUH_RPI_PIO_USB=1`) uses **PIO-USB on `GP2` (D+) and `GP3` (D-)** for your USB keyboard/mouse/hub, keeping the Pico's onboard Micro-USB port free for power.

#### 3. Visual Wiring Diagrams (from [MiSTle-Dev/FPGA-Companion](https://github.com/MiSTle-Dev/FPGA-Companion))
| Raspberry Pi Pico + Tang Nano 20K | Sipeed M0S Dock (BL616) + Tang Nano 20K | ESP32-S2 + Tang Nano 20K |
| :---: | :---: | :---: |
| ![Raspberry Pi Pico Wiring](docs/pico_tn20k.png) | ![M0S Dock Wiring](docs/m0s_dock_tn20k.png) | ![ESP32-S2 Wiring](docs/esp32s2_tn20k.png) |

---

### Step 4: Connect HDMI Display & Controls
- **HDMI Output:** Connect a monitor or TV to the mini-HDMI port — outputs standard **720p60 (`1280×720 @ 60 Hz`)**, scaling the `640×360×16bpp` RGB565 desktop cleanly 2×2 with zero stretching or stripes.
- **Button S2 (`BTN[1]`, Pin 87):** Hardware System Reset.
- **Button S1 (`BTN[0]`, Pin 88):** Toggle 16:9 (`640×360`) / Classic Jornada (`640×240`) viewport scaling.

---

## 💾 MicroSD (`\Storage Card\`) & Persistent Hive-Based Registry

The custom **Windows CE .NET 4.20** BSP in [`wince_bsp/`](wince_bsp/) builds a compact `4.00 MB` (59-module) SH-3 desktop image featuring:
- **Desktop & Apps:** Windows XP-skinned Explorer, Start Menu, Taskbar, **Microsoft WordPad** (`pword.exe`), **Command Prompt** (`cmd.exe`), **Control Panel** (`cplmain.cpl`), native **Calculator** (`calc.exe`), **Task Manager** (`taskmgr.exe`), **Solitaire** (`solitare.exe`), and **FreeCell** (`freecell.exe`).
- **Live MicroSD Driver (`j20k_sd.dll` → `\Storage Card\`):** Full FAT16/FAT32 sector read/write (`CMD17`/`CMD24`) over the FPGA's SPI registers (`0x14000000`). Drop any **Windows CE SH-3 `.exe`** onto your MicroSD card on a PC and launch it directly from `\Storage Card\`!
- **Persistent Hive-Based Registry (`SYSGEN_FSREGHIVE=1`):** On first boot, Windows CE creates `\Storage Card\Documents and Settings\system.hv` and `default\user.hv` with `RegistryFlags=1` (auto-flush on `RegCloseKey`). All Control Panel settings, color schemes, owner info, and saved documents persist permanently across power cycles.
- **USB Input Service (`j20k_input.exe`):** Reads absolute mouse coordinates/buttons (`0x14000010`) and the 16-entry USB HID keyboard FIFO (`0x14000014`) at 60 Hz, injecting mouse clicks and Unicode `PostKeybdMessage` keystrokes directly into GWES.

---

## 🧠 System Architecture

```mermaid
flowchart LR
    subgraph TN20K["Sipeed Tang Nano 20K (GW2AR-LV18QN88C8/I7)"]
        CPU["Hitachi SH7709S (HS3 SH-3)\n24.75 MHz • rsp_pair • 16 KB Cache"]
        MMU["128-Entry 4-Way BSRAM MMU/TLB\n(sh7709s_mmu.sv)"]
        ARB["Dual-Clock SDRAM Arbiter\n16-Entry Write Buffer + READ4 Burst\n(jornada_sdram_arb.v)"]
        SDRAM["32-bit SDR SDRAM Controller\n64.8 MHz • 7.5 MB RAM + 512 KB VRAM\n(sdram32.v)"]
        HD["HD64461 Companion + LCDC\n640x360x16bpp + 32x32 XP HW Cursor\n+ 16550 UART (jornada_hd64461.v)"]
        HDMI["Pipelined SVO TMDS + 4x OSER10\nHDMI 720p60 (74.25 / 371.25 MHz)"]
        SD["MicroSD SPI Master +\nMouse/Kbd MMIO FIFO\n(jornada_sd_spi.v)"]
        COMP["MiSTle FPGA Companion SPI\n(mcu_spi + kbd + mouse)"]
    end

    EXT_MCU["RP2040 / Pi Pico\n(USB Kbd + Mouse)"] -- "5-Wire SPI" --> COMP
    COMP --> SD
    COMP --> HD
    CPU <--> MMU <--> ARB <--> SDRAM
    SDRAM --> HD --> HDMI
    MMU <--> SD
    MMU <--> HD
```

---

## 📊 FPGA Resource Utilization (`GW2AR-LV18QN88C8/I7`)

Synthesized and placed-and-routed with **Gowin EDA V1.9.11.03 Education x64** (`User Code: 0x0000ED86`, `0` Hold violations):

| Resource | Used / Available | Utilization | Breakdown & Details |
| :--- | :---: | :---: | :--- |
| **Logic (LUT4 / ALU / SSRAM)** | **`17,129 / 20,736`** | **`83%`** `█████████████████░░░` | `14,831` LUT4 + `2,136` ALU + `27` SSRAM (RAM16) |
| **Registers (Flip-Flops)** | **`6,568 / 15,915`** | **`42%`** `████████░░░░░░░░░░░░` | `6,518` Logic FF + `50` I/O FF (**`0` Latches!**) |
| **Configurable Logic Slices (CLS)** | **`9,532 / 10,368`** | **`92%`** `██████████████████░░` | Full SH-3 + MMU + Cache + HD64461 + HDMI + Companion |
| **Block SRAM (BSRAM)** | **`43 / 46`** | **`94%`** `███████████████████░` | `40` SDPB + `1` SDPX9B + `2` pROM (16 KB Cache, 128-entry TLB, 4 KB Boot ROM, Dual-Line Video, CLUT, 32×32 XP Cursor) |
| **DSP Slices** | **`3.5 / 24`** | **`14%`** `███░░░░░░░░░░░░░░░░░` | `1× MULT9X9` + `2× MULT18X18` + `1× MULT36X36` (SH-3 MAC/MUL) |
| **IOLOGIC (`OSER10`)** | **`4 / 56`** | **`7%`** `█░░░░░░░░░░░░░░░░░░░` | 3× TMDS Data + 1× Phase-Matched TMDS Clock |
| **I/O Pins** | **`32 / 66`** | **`49%`** `██████████░░░░░░░░░░` | `10` Input + `18` Output (+ internal SiP 32-bit SDR SDRAM) |

---

## 🛠️ Complete Technical Changelog

### 1. Clock Architecture & CPU Performance Tuning (`24.75 MHz` + `rsp_pair`)
- **Files:** [`rtl/jornada_sh7709s_top.sv`](rtl/jornada_sh7709s_top.sv), [`rtl/vendor/gowin_rpll/gowin_rpll.v`](rtl/vendor/gowin_rpll/gowin_rpll.v), [`rtl/vendor/gowin_rpll/gowin_rpll2.v`](rtl/vendor/gowin_rpll/gowin_rpll2.v), [`constraints/Jornada_20K.sdc`](constraints/Jornada_20K.sdc)
- **SDRAM stays rock-solid at `64.8 MHz`** (`180°` phase-shifted `O_sdram_clk` via `u_core_pll`, `PSDA_SEL="1000"`).
- **Independent `24.75 MHz` SH-3 CPU clock** generated via `u_video_pll.CLKOUTD3 (123.75 MHz) ÷ 5` (`Gowin_CLKDIV`), giving `+15%` CPU frequency without disturbing SDRAM or HDMI timing.
- **32-bit Dual-Instruction Pair Fetch (`rsp_pair`)** enabled in [`sh7709s_mmu_lbus.sv`](rtl/cpu/hs3/cpu_core/sh7709s_mmu_lbus.sv) with fixed `pair_pc <= {fetch_pending_pc[31:2], 2'b10}` in [`int_pipe.sv`](rtl/cpu/hs3/cpu_core/int_pipe.sv#L3444) (eliminating literal-pool `+4` offset drift and boosting IPC by ~30–40%).
- **SH-3 Pipeline & MMU Bugfixes:** Fixed `o_IF_FLUSH` fetch-fault deadlock on speculative branch redirects (`int_pipe.sv:2682`), enforced D-over-I response priority in `sh7709s_mmu_lbus.sv`, and verified full 128-entry 4-way BSRAM MMU/TLB (`sh7709s_mmu.sv`) under WinCE 4.20 multi-process virtual memory.

### 2. 32-Bit SDR SDRAM Arbiter, 16-Entry Write Buffer & `READ4` Burst
- **Files:** [`rtl/memory/sdram32.v`](rtl/memory/sdram32.v), [`rtl/memory/jornada_sdram_arb.v`](rtl/memory/jornada_sdram_arb.v)
- **16-Entry Dual-Clock Gray-Code Write Buffer FIFO (`wbuf`)** ported from `Next186-Tang-Nano-20K`, letting back-to-back CPU stores and RGB565 GUI blits retire in 1 `clk_cpu` cycle while strictly draining before reads.
- **4-Word (`16-byte`) Cache-Line Burst Prefetch (`READ4` + `rbuf[0..3]`):** Fills an entire 16-byte SH-3 cache line in one open-row SDRAM transaction so 3 of every 4 miss words hit in 1 CPU cycle.
- **Artifact-Free `READ8` Video Scanline Burst:** Spaces `CMD_Read` with 1 `CMD_NOP` between reads (22 clocks per 8 words), completely eliminating vertical `DQ` settling stripes on high-contrast HDMI edges.

### 3. HD64461 LCDC, Native 16:9 720p60 HDMI & Hardware Windows XP Cursors
- **Files:** [`rtl/video/jornada_hd64461.v`](rtl/video/jornada_hd64461.v), [`rtl/video/jornada_vga_timing.v`](rtl/video/jornada_vga_timing.v), [`rtl/vendor/hdmi/svo_tmds.v`](rtl/vendor/hdmi/svo_tmds.v)
- **2-Stage Pipelined TMDS Encoder (`svo_tmds.v`)** raising `clk_pixel` Fmax from `64.1 MHz` to **`90+ MHz`** (`> 74.25 MHz`), paired with a **4th `OSER10`** on `tmds_clk` (`10'b1111100000`) for exact bit-eye alignment.
- **Dynamic 32×32 `AND/XOR` Hardware Cursor Sprite BSRAM (`u_cur_ram`):** Pre-initialized with the authentic Windows XP arrow and updated live by WinCE `ddi_flat.dll` (`SetPointerShape`) via `0xB0001040` (hotspot) and `0xB0001100..0xB00011FE` (128×16-bit mask/image) — supports black, white, transparent, and true XOR background invert (I-Beam text cursor) at 60 FPS with 0% CPU overhead.

### 4. RP2040 FPGA Companion USB Input & MicroSD FAT16 Boot ROM
- **Files:** [`rtl/memory/jornada_sd_spi.v`](rtl/memory/jornada_sd_spi.v), [`rtl/input/jornada_companion_kbd.v`](rtl/input/jornada_companion_kbd.v), [`rtl/input/jornada_companion_mouse.v`](rtl/input/jornada_companion_mouse.v), [`tools/build_jornada_rom.py`](tools/build_jornada_rom.py)
- Added MMIO registers `0xB4000010` (`MOUSE_ABS`: X/Y/buttons) and `0xB4000014` (`KBD_FIFO`: 16-entry pop-on-read USB HID FIFO), filtering RP2040 `CMD 1` packets to byte 0 (`byte_cnt == 0`) so trailing PS/2 compatibility bytes never cause duplicate characters.
- 4 KB internal SH-3 Boot ROM performs SDRAM self-test, initializes MicroSD over SPI (`200 kHz → 3.1 MHz`), parses FAT16, loads `WINCE.BIN` (or `NETBSD.BIN`), enables the SH-3 cache, and jumps cleanly to the OS kernel.

---

## 📌 Complete Tang Nano 20K Pinout (`constraints/Jornada_20K.cst`)

| Interface | Signal Name | FPGA Pin | I/O Standard | Notes |
| :--- | :--- | :---: | :---: | :--- |
| **System Clock** | `clk27M` | **4** | `LVCMOS33` | Onboard 27 MHz Crystal Oscillator |
| **Buttons** | `BTN[0]` (S1) | **88** | `LVCMOS33` | Toggle 16:9 (`640×360`) / Classic (`640×240`) scale |
| | `BTN[1]` (S2) | **87** | `LVCMOS33` | Hardware System Reset |
| **HDMI (TMDS)** | `tmds_clk_p` / `n` | **33, 34** | `LVDS` | 720p60 Digital Video Clock (`OSER10`) |
| | `tmds_d_p[0]` / `n[0]` | **35, 36** | `LVDS` | TMDS Blue Channel |
| | `tmds_d_p[1]` / `n[1]` | **37, 38** | `LVDS` | TMDS Green Channel |
| | `tmds_d_p[2]` / `n[2]` | **39, 40** | `LVDS` | TMDS Red Channel |
| **MicroSD Slot** | `spi_clk` | **83** | `LVCMOS33` | Onboard MicroSD Card (SPI Mode) |
| | `spi_mosi` | **82** | `LVCMOS33` | |
| | `spi_miso` | **84** | `LVCMOS33` | |
| | `mmc_ncs` | **81** | `LVCMOS33` | |
| | `spi_pup[0:1]` | **80, 85** | `LVCMOS33` | Driven high (`1'b1`) pull-ups on `DAT1/DAT2` |
| **FPGA Companion** | `mcu_spi_csn` | **56** | `LVCMOS33` | Pi Pico `GP17` |
| | `mcu_spi_sck` | **54** | `LVCMOS33` | Pi Pico `GP18` |
| | `mcu_spi_mosi` | **41** | `LVCMOS33` | Pi Pico `GP19` |
| | `mcu_spi_miso` | **42** | `LVCMOS33` | Pi Pico `GP16` |
| | `mcu_spi_irq` | **51** | `LVCMOS33` | Pi Pico `GP22` |
| **Direct PS/2** | `ps2_kb_clk` / `dat` | **27, 28** | `LVCMOS33` | Open-collector 3.3 V fallback keyboard |
| **UART (HD64461)** | `usart_tx` / `rx` | **69, 70** | `LVCMOS33` | `115200 8N1` Console + Live `?` CPU Probe |
| **Onboard LEDs** | `LED[5:0]` | **20..15** | `LVCMOS33` | Active-Low Status (`SDRAM`, `BUS`, `SD`, `HID`, `PEN`, `IRQ`) |

---

## 🔨 Building from Source

### 1. Build the FPGA Bitstream (Gowin EDA)
1. Install **Gowin EDA** (tested with **Gowin V1.9.11.03 Education x64**).
2. Run the one-command CLI build from the repository root:
   ```bash
   "C:\Gowin\Gowin_V1.9.11.03_Education_x64\IDE\bin\gw_sh.exe" build.tcl
   ```
3. The generated bitstream is written to [`impl/pnr/Jornada_20K.fs`](impl/pnr/Jornada_20K.fs).

### 2. Build / Customize the Windows CE 4.20 Image
See [`WINCE42_BUILD_GUIDE.md`](WINCE42_BUILD_GUIDE.md) for the complete **Windows CE Platform Builder 4.20** SH-3 BSP setup, memory layout (`0x8C000000..0x8C780000`), `ddi_flat.cpp` hardware cursor hooks, `j20k_input.c`, `j20k_sd.c`, and Hive-Based Registry configuration.

---

## 📜 License, Trademarks & Legal Disclaimer

### Open-Source Licenses
- **HyperSquid3 (`HS3`) SH-3 Core (`rtl/cpu/hs3/`):** Upstream BSD License (© **ika-musume**).
- **SimpleVOut (SVO) HDMI Encoder (`rtl/vendor/hdmi/`):** ISC License (© **Clifford Wolf**).
- **SDRAM Controller (`rtl/memory/sdram32.v`):** Apache-2.0 License (derived from **nand2mario**).
- **MiSTle FPGA Companion Protocol (`rtl/vendor/companion/`):** **Till Harbaum & MiSTle-Dev Contributors**.
- **WinCE-SH3-Tang-Nano-20K (`Jornada-20K`) SoC Integration, HD64461, Boot ROM, Open-Source BSP (`wince_bsp/`) & Documentation:** MIT License (© **Paul Stetsun**).

### Trademarks & Third-Party Copyrights
- **Microsoft®, Windows®, Windows CE®, Windows CE .NET®, Windows XP®, WordPad, FreeCell, and all related operating system logos, icons, and visual assets** shown in demonstration photographs are registered trademarks and copyrighted property of **Microsoft Corporation**.
- **HP®** and **Jornada®** are registered trademarks of **HP Inc.**
- **SuperH™, SH-3, SH7709S, and HD64461** are trademarks of **Renesas Electronics Corporation / Hitachi, Ltd.**
- **Tang Nano 20K** is a trademark of **Sipeed**; **GW2AR** is a trademark of **Gowin Semiconductor Corp.**
- This project is an **independent, non-commercial, educational open-source hardware experiment**. It is **not affiliated with, endorsed by, or sponsored by** Microsoft Corporation, HP Inc., Renesas Electronics, Gowin Semiconductor, or Sipeed.
- **No proprietary Microsoft Windows CE binaries, ROMs, or copyrighted third-party software are hosted or distributed** in this repository or its releases. All screenshots are provided solely for educational and technical demonstration of hardware compatibility.

### Disclaimer of Warranty & Limitation of Liability
THIS HARDWARE DESIGN, BITSTREAM, BSP SOURCE CODE, AND DOCUMENTATION ARE PROVIDED **"AS IS"**, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE, AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY CLAIM, HARDWARE DAMAGE, DATA LOSS, OR OTHER LIABILITY ARISING FROM THE USE OR MISUSE OF THIS PROJECT. YOU ARE SOLELY RESPONSIBLE FOR COMPLYING WITH APPLICABLE SOFTWARE LICENSES FOR ANY OPERATING SYSTEM OR APPLICATION YOU RUN ON YOUR OWN HARDWARE.
