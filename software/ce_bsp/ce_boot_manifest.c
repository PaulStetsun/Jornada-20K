#include "ce_boot_manifest.h"

static const uint8_t ce_boot_magic[8] = {
    (uint8_t)'J', (uint8_t)'C', (uint8_t)'E', (uint8_t)'B',
    (uint8_t)'O', (uint8_t)'O', (uint8_t)'T', (uint8_t)'1'
};

static uint32_t read_le32(const uint8_t *data)
{
    return (uint32_t)data[0] |
           ((uint32_t)data[1] << 8) |
           ((uint32_t)data[2] << 16) |
           ((uint32_t)data[3] << 24);
}

int ce_boot_manifest_parse(
    const uint8_t sector[CE_BOOT_MANIFEST_SECTOR_SIZE],
    ce_boot_manifest *manifest)
{
    uint32_t version;
    uint32_t stored_checksum;
    uint32_t calculated_checksum = 0;
    uint32_t sector_count;
    uint32_t ram_end;
    uint32_t i;

    if (sector == 0 || manifest == 0)
        return -1;

    for (i = 0; i < 8u; ++i) {
        if (sector[i] != ce_boot_magic[i])
            return -1;
    }

    version = read_le32(&sector[8]);
    if (version != CE_BOOT_MANIFEST_VERSION)
        return -1;

    manifest->image_lba = read_le32(&sector[12]);
    manifest->image_size_bytes = read_le32(&sector[16]);
    manifest->ram_start = read_le32(&sector[20]);
    manifest->ram_size = read_le32(&sector[24]);
    stored_checksum = read_le32(&sector[28]);

    for (i = 0; i < 28u; ++i)
        calculated_checksum += sector[i];

    if (stored_checksum != calculated_checksum ||
        manifest->image_lba == 0u ||
        manifest->image_size_bytes < 27u ||
        manifest->ram_size == 0u)
        return -1;

    ram_end = manifest->ram_start + manifest->ram_size;
    if (ram_end <= manifest->ram_start)
        return -1;

    sector_count =
        ((manifest->image_size_bytes - 1u) / CE_BOOT_MANIFEST_SECTOR_SIZE) + 1u;
    if (sector_count - 1u > 0xFFFFFFFFu - manifest->image_lba)
        return -1;

    return 0;
}
