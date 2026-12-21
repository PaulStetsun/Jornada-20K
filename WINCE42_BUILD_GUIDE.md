# Гайд-промпт для сборки Windows CE 4.20 (SH-3) под Jornada-20K (Tang Nano 20K)

> Скопируй этот файл целиком в чат с AI-агентом на втором компьютере, где установлен **Windows CE Platform Builder 4.20** (`E:\Program Files (x86)\Windows CE Platform Builder\4.20\` и `E:\WINCE420\`).

---

## Цель задачи
Собрать компактный плоский загрузочный образ **Windows CE 4.20 (`NK.NB0` -> `WINCE.BIN`)** под архитектуру **Hitachi SH-3 Little-Endian (`SH3` / `SH7709S`)**, который:
1. Помещается в **7.5 МБ основной ОЗУ** (`0x8C000000..0x8C77FFFF`): размер `NK.NB0` строго **<= 5.0–5.5 МБ**, чтобы осталось **2.0–2.5 МБ** свободной RAM для `nk.exe`, `filesys.exe`, `gwes.exe`, `explorer.exe`.
2. Запускается напрямую загрузчиком **Jornada-20K** с FAT16 MicroSD-карты (файл `WINCE.BIN` в корне SD-карты).
3. Работает на уже прошитой и проверенной (на реальной NetBSD 11.1 `HP 620LX`) FPGA-плате **Sipeed Tang Nano 20K (`Jornada-20K`)**.

---

## Окружение на этом компьютере
- Platform Builder 4.20 IDE: `E:\Program Files (x86)\Windows CE Platform Builder\4.20\`
- Корень WinCE 4.20: `E:\WINCE420\`
- Дополнительно можно клонировать `https://github.com/MelonameDaBlueKid/WindowsCE-BetterTools` (только если нужны вспомогательные утилиты/SDK для сборки тестовых `.exe` приложений под SH-3; для сборки самой ОС `NK.NB0` используются родные компилятор, библиотеки `E:\WINCE420\PUBLIC\...\SH3\RETAIL` и `romimage.exe` из `E:\WINCE420\`).

---

## Точная спецификация железа FPGA Jornada-20K (Tang Nano 20K)

Плата аппаратно совместима с **HP Jornada 620LX (SH7709S + HD64461)** и уже проверена полной загрузкой NetBSD 11.1/hpcsh (`HP 620LX`):

### 1. Процессор и состояние при передаче управления от Boot ROM
- **CPU**: Hitachi SH7709S (**SH-3 Little-Endian**), `16.200 MHz` (`PCLOCK = 4.050 MHz`).
- **Кэш**: 16 КБ 4-way unified (`CCR = 0xFFFFFFEC`), уже сброшен и включён загрузчиком в режиме write-through (`CCR = 0x0000000B`).
- **MMU**: 128-входовый 4-way TLB (`MMUCR = 0xFFFFFFE0`, `PTEH = 0xFFFFFFF0`, `PTEL = 0xFFFFFFF4`, `TTB = 0xFFFFFFF8`, `TEA = 0xFFFFFFFC`, плюс memory-mapped `SH3_MMUAA = 0xF2000000` и `SH3_MMUDA = 0xF3000000`). При передаче управления `MMUCR.AT = 0` (MMU выключен).
- **Регистр статуса `SR`**: загрузчик уже переключил `SR = 0x400000F0` (`MD=1`, `RB=0` банк 0, `BL=0`, `IMASK=0xF`).
- **Точка входа**: загрузчик копирует `WINCE.BIN` целиком с SD-карты в физическую память `0x0C000000` (через `0xAC000000`) и делает `jmp @0xAC000000`.
- **ВАЖНО (проверка заголовка Boot ROM)**: текущий Boot ROM перед запуском проверяет, что **нулевой байт файла `WINCE.BIN` равен `0x36`**!
  - В SH-3 инструкция `0xA036` (байты `36 A0` в Little-Endian) — это `bra +0x70` (переход на `0xAC000070`).
  - Поэтому, если у собранного `NK.NB0` первый байт не `0x36`, нужно либо положить в первые 4 байта `0xA036, 0x0009` (`bra 0x70; nop`) с трамплином на `0x70`, который прыгает на `StartUp` (`0x8C001000`), либо пропатчить `pTOC`/entry на `0x8C001000` с 4 КБ трамплином в `0x8C000000..0x8C000FFF`.

### 2. Карта памяти (8 МБ SDRAM всего)
- **Основная ОЗУ (7.5 МБ)**:
  - Физически: `0x0C000000 .. 0x0C77FFFF`
  - P1 (кэшируемая): `0x8C000000 .. 0x8C77FFFF`
  - P2 (некэшируемая): `0xAC000000 .. 0xAC77FFFF`
  - Area 3 Bank 1 (`0x0E000000 .. 0x0FFFFFFF`) не отображается (читается `0`, записи игнорируются).
- **Видеобуфер HDMI (512 КБ, изолирован в верхней части SDRAM)**:
  - Физически: `0x12000000 .. 0x1207FFFF`
  - P2 (некэшируемый): **`0xB2000000 .. 0xB207FFFF`**

### 3. Периферия
- **HD64461 Companion (`0xB0000000`)**:
  - **LCDC (`0xB0001000`)**:
    - `0xB0001000` (`LCDCBAR`): базовое смещение VRAM (`0x0000`)
    - `0xB0001002` (`LCDCLOR`): шаг строки в байтах (`640` для 8bpp, `1280` для 16bpp)
    - `0xB0001004` (`LCDCCR`): бит 0 = Display ON, бит 15 = аппаратный курсор FPGA (записать `0x0001`, чтобы отключить аппаратный курсор, когда WinCE начнёт рисовать свой)
    - `0xB000101E` (`LDR3`): `0x0004` = `8bpp CLUT` (по умолчанию, палитра 0..15 уже загружена стандартной 16-цветной WinCE), `0x0008` = `16bpp RGB565`
    - `0xB0001030` (`CPTWAR`): индекс палитры в битах `[15:8]`
    - `0xB0001032` (`CPTWDR`): последовательно 3 записи 6-битных R, G, B (`bits [5:0]`)
    - Разрешение: **нативное 16:9 `640 × 360`** (выводится на HDMI `1280×720@60` с чётким масштабом `2×2`, влезает в 512 КБ VRAM: 230 КБ в 8bpp / 460 КБ в 16bpp RGB565; по кнопке S1 доступен классический режим `640×240`). Идеально для стандартного `ddi_flat.dll` с `FrameBuffer = 0xB2000000`, `Width = 640`, `Height = 360`!
  - **UART 16550 (`0xB0008000`, шаг 2 байта, 115200 8N1 -> USB-UART `COM9`)**:
    - `+0x00`: `RBR`/`THR` (приём/передача байта)
    - `+0x02`: `IER`
    - `+0x04`: `IIR` (`0x04`=RX, `0x02`=TX, `0x01`=none)
    - `+0x06`: `LCR`
    - `+0x0A`: `LSR` (`0x20` = TX ready, `0x40` = TX empty, `0x01` = RX ready)
    - Использовать для `OEMInitDebugSerial()` / `OEMWriteDebugByte()` — сразу увидим всю отладку WinCE по `COM9`!
  - **INTC (`0xB0005000`)**: `NIRR` (`+0x00`, W1C), `NIMR` (`+0x02`), активный низкий выход на `IRQ4` (`PTH[4]`, `INTEVT2 = 0x680`).
- **Встроенная периферия SH7709S**:
  - **TMU (`0xFFFFFE90..B8`)**: 3 таймера (`TMU0` `INTEVT = 0x400`, `PCLOCK = 4.050 MHz`, `TPSC = 3'b100` подключён к 16.384 кГц RTC).
  - **RTC (`0xFFFFFEC0..DE`)**: работает от 32.768 кГц.
  - **INTC (`0xFFFFFEE0..EF`, `0xA4000000..1F`)**: полная таблица прерываний SH7709S.
  - **Клавиатура (`IOPORT / PFC 0xA4000100..3F`)**: стандартная матрица HP Jornada 620LX 8×16 (`PTD/PTE` колонки → `PTC/PTF` строки), подключена к USB-клавиатуре через RP2040.
  - **Мышь / тачскрин (`ADC 0xA4000180..9F`)**: SH7709 ADC + `IRQ3` (`PTH[3]`, active-low pen-down), подключена к USB-мыши через RP2040.

---

## Пошаговый план сборки в `E:\WINCE420\`

1. **Проверить установленные BSP и CPU в `E:\WINCE420\`**:
   - Проверить наличие `E:\WINCE420\PUBLIC\COMMON\OAK\LIB\SH3\RETAIL\` и `E:\WINCE420\PLATFORM\` (например `KEYWEST`, `CEPC`, `SOLUTION_ENGINE`, `ASPEN`, `H3` или любой SH3 BSP).
   - Если SH3 BSP есть — скопировать его в `E:\WINCE420\PLATFORM\JORNADA20K\`.

2. **Настроить `config.bib` в BSP (`PLATFORM\JORNADA20K\FILES\config.bib`)**:
   ```ini
   MEMORY
       NK        8C001000  004FF000  RAMIMAGE   ; ~5.0 МБ (оставляем 4 КБ 8C000000 под трамплин)
       RAM       8C500000  00280000  RAM        ; 2.5 МБ ОЗУ (строго до 0x8C780000!)

   CONFIG
       COMPRESSION=ON
       KERNELFIXUPS=ON
       AUTOSIZE=ON
       ROMSTART=8C001000
       ROMWIDTH=32
       ROMSIZE=004FF000
   ```
   *(Если образ получится 4.0 МБ — уменьшить `NK` до `00400000`, а `RAM` увеличить до `00380000`, чтобы WinCE жила свободнее!)*

3. **Адаптировать OAL (`PLATFORM\JORNADA20K\KERNEL\HAL\`)**:
   - `OEMInitDebugSerial()` / `OEMWriteDebugByte(BYTE c)`: вывод в `*(volatile BYTE*)0xB0008000` с ожиданием `(*(volatile BYTE*)0xB000800A & 0x20)`.
   - `OEMInit()`: настроить `TMU0` (`0xFFFFFE90`) на системный тик 1 мс (`1000 Гц` от `PCLOCK/4 = 1.0125 MHz` → `TCOR0 = 1012`), включить прерывание `TMU0` в `IPRA`.
   - `OEMAddressTable` (`oemaddrtab_cfg.inc` / `init.c`): прописать статическое отображение:
     - `0x8C000000` -> `0x0C000000` (8 МБ, SDRAM)
     - `0xB0000000` -> `0x10000000` (32 МБ, HD64461 regs, uncached)
     - `0xB2000000` -> `0x12000000` (1 МБ, HD64461 VRAM, uncached)
   - В `StartUp`: не трогать инициализацию контроллера SDRAM (BSC уже работает в FPGA!), сразу переходить к `KernelStart`.

4. **Настроить минимальный набор драйверов (Display + Keyboard + Touch)**:
   - **Display**: включить стандартный драйвер **`ddi_flat.dll`** (`BSP_DISPLAY_FLAT=1`) с параметрами в `platform.reg`:
     - `FrameBuffer = 0xB2000000`
     - `Width = 640`, `Height = 360` (нативный 16:9 720p!), `Bpp = 16` (RGB565: предварительно записать `1280` в `0xB0001002` и `0x0008` в `0xB000101E`, и `0x0001` в `0xB0001004`), либо `Bpp = 8` (без смены регистров).
   - **Клавиатура**: драйвер матрицы Jornada 620LX (или временно `nop` для первого запуска рабочего стола, затем добавить `pfckbd` на `PTD/PTE/PTC/PTF`).
   - **Тачскрин**: драйвер `ADC` (`0xA4000180`, `IRQ3`), либо временно `nop` для первого теста.

5. **Создать минимальную конфигурацию ОС (Platform Wizard / `sysgen`)**:
   - Шаблон: **Tiny Kernel** + добавить только:
     - `GWES` (базовая графика, окна, шрифт Tahoma/Courier)
     - `Standard Shell` (`explorer.exe`, панель задач, кнопка Start) или `Command Shell` (`cmd.exe`)
     - `RAM and ROM File System`
   - Собрать (`blddemo -q` или через Platform Builder IDE: `Build Platform → Make Image`) → получить `NK.NB0`.
   - Убедиться, что размер `NK.NB0` **<= 5.5 МБ**.

6. **Подготовить файл `WINCE.BIN` для SD-карты**:
   - Склеить 4 КБ SH-3 трамплин (начинается с `0xA036 0x0009`, печатает `WCE\r\n` на `0xB0008000` и прыгает на `0x8C001000`) + сам `NK.NB0` (размещённый с `0x8C001000`).
   - Сохранить результат как **`WINCE.BIN`** в корень FAT16 MicroSD-карты.
   - Вставить SD-карту в Tang Nano 20K, нажать **S2** и смотреть отладочный вывод на `COM9` (`115200 8N1`) и рабочий стол Windows CE 4.20 на HDMI!
