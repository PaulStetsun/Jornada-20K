#ifndef CE_BOOT_MANIFEST_H
#define CE_BOOT_MANIFEST_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CE_BOOT_MANIFEST_SECTOR_SIZE 512u
#define CE_BOOT_MANIFEST_VERSION    1u
#define CE_BOOT_MANIFEST_IMAGE_LBA  1u

typedef struct ce_boot_manifest {
    uint32_t image_lba;
    uint32_t image_size_bytes;
    uint32_t ram_start;
    uint32_t ram_size;
} ce_boot_manifest;

/* Parse and checksum-validate the sector-zero JCEBOOT1 manifest. */
int ce_boot_manifest_parse(
    const uint8_t sector[CE_BOOT_MANIFEST_SECTOR_SIZE],
    ce_boot_manifest *manifest);

#ifdef __cplusplus
}
#endif

#endif
