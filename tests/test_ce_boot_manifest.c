#include "ce_boot_manifest.h"

#include <stdio.h>
#include <string.h>

static void put_le32(uint8_t *data, uint32_t value)
{
    data[0] = (uint8_t)(value >> 0);
    data[1] = (uint8_t)(value >> 8);
    data[2] = (uint8_t)(value >> 16);
    data[3] = (uint8_t)(value >> 24);
}

static void finish_checksum(uint8_t sector[CE_BOOT_MANIFEST_SECTOR_SIZE])
{
    uint32_t sum = 0;
    uint32_t i;
    for (i = 0; i < 28u; ++i)
        sum += sector[i];
    put_le32(&sector[28], sum);
}

static void make_manifest(uint8_t sector[CE_BOOT_MANIFEST_SECTOR_SIZE])
{
    memset(sector, 0, CE_BOOT_MANIFEST_SECTOR_SIZE);
    memcpy(sector, "JCEBOOT1", 8u);
    put_le32(&sector[8], 1u);
    put_le32(&sector[12], 1u);
    put_le32(&sector[16], 563u);
    put_le32(&sector[20], 0xAC000000u);
    put_le32(&sector[24], 0x00800000u);
    finish_checksum(sector);
}

static int check(int condition, const char *message)
{
    if (condition)
        return 0;
    fprintf(stderr, "FAIL: %s\n", message);
    return 1;
}

int main(void)
{
    uint8_t sector[CE_BOOT_MANIFEST_SECTOR_SIZE];
    ce_boot_manifest manifest;
    int failures = 0;

    make_manifest(sector);
    failures += check(ce_boot_manifest_parse(sector, &manifest) == 0,
                      "valid manifest");
    failures += check(manifest.image_lba == 1u &&
                      manifest.image_size_bytes == 563u,
                      "image sector and exact file length");
    failures += check(manifest.ram_start == 0xAC000000u &&
                      manifest.ram_size == 0x00800000u,
                      "declared SDRAM window");

    make_manifest(sector);
    sector[12] ^= 1u;
    failures += check(ce_boot_manifest_parse(sector, &manifest) != 0,
                      "checksum corruption");

    make_manifest(sector);
    put_le32(&sector[12], 0xFFFFFFF0u);
    put_le32(&sector[16], 0xFFFFFFFFu);
    finish_checksum(sector);
    failures += check(ce_boot_manifest_parse(sector, &manifest) != 0,
                      "LBA range wraparound");

    make_manifest(sector);
    put_le32(&sector[20], 0xFFFFF000u);
    put_le32(&sector[24], 0x00002000u);
    finish_checksum(sector);
    failures += check(ce_boot_manifest_parse(sector, &manifest) != 0,
                      "RAM address wraparound");

    make_manifest(sector);
    put_le32(&sector[8], 2u);
    finish_checksum(sector);
    failures += check(ce_boot_manifest_parse(sector, &manifest) != 0,
                      "unsupported manifest version");

    if (failures != 0)
        return 1;

    printf("PASS: CEBOOT manifest signature, version, checksum, LBA and RAM bounds\n");
    return 0;
}
