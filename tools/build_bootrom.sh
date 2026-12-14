#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CC="${SH4_CC:-sh4-linux-gnu-gcc}"
OBJCOPY="${SH4_OBJCOPY:-sh4-linux-gnu-objcopy}"
OBJDUMP="${SH4_OBJDUMP:-sh4-linux-gnu-objdump}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for tool in "$CC" "$OBJCOPY" "$OBJDUMP"; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "Missing $tool. Install gcc-sh4-linux-gnu and binutils-sh4-linux-gnu." >&2
        exit 1
    }
done

# GCC's SH-4 driver is used as the available cross compiler, but GAS is
# explicitly restricted to the SH-3 instruction set for every translation
# unit. Any accidentally emitted SH-4-only opcode must fail the build.
COMMON_FLAGS=(
    -mb -m4-nofpu
    -std=c99
    -ffreestanding -fno-builtin -fno-common
    -fno-stack-protector -fno-pic -fno-pie
    -fno-unwind-tables -fno-asynchronous-unwind-tables
    -ffunction-sections -fdata-sections
    -Wall -Wextra -Werror -Os
    -Wa,--isa=sh3
    -I"$ROOT/software/ce_bsp"
)

"$CC" "${COMMON_FLAGS[@]}" -c \
    "$ROOT/bootrom/jornada_boot.S" -o "$TMP/jornada_boot.o"

for source in \
    sh7709_sdc.c \
    ce_msbin_loader.c \
    ce_boot_manifest.c \
    sh7709_msbin_loader.c
do
    "$CC" "${COMMON_FLAGS[@]}" -c \
        "$ROOT/software/ce_bsp/$source" -o "$TMP/${source%.c}.o"
done

# Do not pass -mb to the GCC driver at link time: the packaged linker
# omits the shelf_linux emulation. Object files are already big-endian;
# -Wl,-EB selects big-endian output using the supported default emulation.
"$CC" -m4-nofpu -nostdlib -nostartfiles -nodefaultlibs \
    -Wl,-EB \
    -Wl,-T,"$ROOT/bootrom/jornada_boot.ld" \
    -Wl,--gc-sections -Wl,--no-undefined -Wl,--build-id=none \
    -Wl,-Map,"$TMP/jornada_boot.map" \
    "$TMP/jornada_boot.o" \
    "$TMP/sh7709_sdc.o" \
    "$TMP/ce_msbin_loader.o" \
    "$TMP/ce_boot_manifest.o" \
    "$TMP/sh7709_msbin_loader.o" \
    -o "$TMP/jornada_boot.elf"

"$OBJCOPY" -O binary -j .text "$TMP/jornada_boot.elf" "$TMP/jornada_boot.bin"
"$OBJDUMP" -d "$TMP/jornada_boot.elf" > "$ROOT/bootrom/jornada_boot.dis"
"$OBJDUMP" -h "$TMP/jornada_boot.elf" > "$TMP/jornada_boot.sections"

ROM_SIZE="$(wc -c < "$TMP/jornada_boot.bin")"
if (( ROM_SIZE == 0 || ROM_SIZE > 16384 )); then
    echo "Invalid boot ROM size: ${ROM_SIZE} bytes (maximum 16384)" >&2
    cat "$TMP/jornada_boot.sections" >&2
    exit 1
fi

python3 "$ROOT/tools/bootrom_to_verilog.py" \
    "$TMP/jornada_boot.bin" "$ROOT/rtl/boot/jornada_boot_rom.v"

echo "Boot ROM generated: rtl/boot/jornada_boot_rom.v (${ROM_SIZE} bytes)"
echo "SH-3 instruction-set assembler restriction: enabled"
