#ifndef CE_MSBIN_LOADER_H
#define CE_MSBIN_LOADER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CE_MSBIN_SECTOR_SIZE 512u
#define CE_MSBIN_MAGIC_SIZE  7u

typedef int (*ce_msbin_read_sector_fn)(
    void *context, uint32_t lba, uint8_t sector[CE_MSBIN_SECTOR_SIZE]);

typedef int (*ce_msbin_write_memory_fn)(
    void *context, uint32_t address, const uint8_t *data, uint32_t length);

typedef struct ce_msbin_load_config {
    void *context;
    ce_msbin_read_sector_fn read_sector;
    ce_msbin_write_memory_fn write_memory;
    uint32_t first_lba;
    uint32_t file_size_bytes; /* Exact file length; excludes final-sector padding. */
    uint32_t ram_start;
    uint32_t ram_size;
} ce_msbin_load_config;

typedef struct ce_msbin_load_result {
    uint32_t entry_point;
    uint32_t image_start;
    uint32_t image_span;
    uint32_t segment_count;
    uint32_t bytes_written;
} ce_msbin_load_result;

typedef enum ce_msbin_result_code {
    CE_MSBIN_OK = 0,
    CE_MSBIN_EINVAL = -1,
    CE_MSBIN_EREAD = -2,
    CE_MSBIN_EFORMAT = -3,
    CE_MSBIN_EBOUNDS = -4,
    CE_MSBIN_ECHECKSUM = -5,
    CE_MSBIN_EWRITE = -6,
    CE_MSBIN_EENTRY = -7,
    CE_MSBIN_EBUSY = -8
} ce_msbin_result_code;

/*
 * Stream a B000FF/MSBIN image from consecutive 512-byte sectors.
 *
 * The image is parsed as a byte stream, so headers, record headers and data
 * may cross sector boundaries. All MSBIN integer fields are little-endian;
 * payload bytes are copied unchanged. Each record is checksum-verified and
 * range-checked before the next record is accepted.
 *
 * RAM writes are supplied by a callback so this parser can be host-tested.
 * On the SH-3 target the callback normally writes to the configured uncached
 * SDRAM alias. The caller must not jump to entry_point unless CE_MSBIN_OK is
 * returned. A checksum failure can leave earlier records in RAM, but the
 * loader never reports a successful entry point in that case.
 *
 * This validates the container, not CE ROMHDR/TOC contents or BSP/OAL
 * compatibility. The exact file_size_bytes must be known by the caller.
 */
int ce_msbin_load(const ce_msbin_load_config *config,
                  ce_msbin_load_result *result);

#ifdef __cplusplus
}
#endif

#endif
