#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AS="${SH4_AS:-sh4-linux-gnu-as}"
OBJCOPY="${SH4_OBJCOPY:-sh4-linux-gnu-objcopy}"
OBJDUMP="${SH4_OBJDUMP:-sh4-linux-gnu-objdump}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for tool in "$AS" "$OBJCOPY" "$OBJDUMP"; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "Missing $tool. Install binutils-sh4-linux-gnu." >&2
        exit 1
    }
done

"$AS" --isa=sh4 --big -o "$TMP/jornada_boot.o" "$ROOT/bootrom/jornada_boot.S"
"$OBJCOPY" -O binary -j .text "$TMP/jornada_boot.o" "$TMP/jornada_boot.bin"
python3 "$ROOT/tools/bootrom_to_verilog.py" "$TMP/jornada_boot.bin" "$ROOT/rtl/boot/jornada_boot_rom.v"
"$OBJDUMP" -d "$TMP/jornada_boot.o" > "$ROOT/bootrom/jornada_boot.dis"
echo "Boot ROM generated: rtl/boot/jornada_boot_rom.v"
