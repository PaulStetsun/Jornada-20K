#include "sh7709_msbin_loader.h"
#include "sh7709_sdc.h"
#include "ce_boot_manifest.h"

#define SH7709_SDRAM_P2_BASE 0xAC000000u
#define SH7709_CE_RAM_SIZE   0x007F0000u /* top 64 KiB reserved for loader stack/result */

typedef struct sh7709_msbin_context {
    uint32_t timeout_per_sector;
} sh7709_msbin_context;

static int sh7709_msbin_read_sector(void *context,
                                    uint32_t lba,
                                    uint8_t sector[CE_MSBIN_SECTOR_SIZE])
{
    const sh7709_msbin_context *loader =
        (const sh7709_msbin_context *)context;

    return sh7709_sdc_read_sector(lba, sector,
                                  loader->timeout_per_sector) == SH7709_SDC_OK
               ? 0
               : -1;
}

static int sh7709_msbin_write_memory(void *context,
                                     uint32_t address,
                                     const uint8_t *data,
                                     uint32_t length)
{
    volatile uint8_t *destination =
        (volatile uint8_t *)(uintptr_t)address;
    uint32_t i;

    (void)context;
    for (i = 0u; i < length; ++i)
        destination[i] = data[i];

    return 0;
}

int sh7709_load_ce_msbin(uint32_t first_lba,
                         uint32_t file_size_bytes,
                         uint32_t ram_start,
                         uint32_t ram_size,
                         uint32_t timeout_per_sector,
                         ce_msbin_load_result *result)
{
    sh7709_msbin_context context;
    ce_msbin_load_config config;

    context.timeout_per_sector = timeout_per_sector;

    config.context = &context;
    config.read_sector = sh7709_msbin_read_sector;
    config.write_memory = sh7709_msbin_write_memory;
    config.first_lba = first_lba;
    config.file_size_bytes = file_size_bytes;
    config.ram_start = ram_start;
    config.ram_size = ram_size;

    return ce_msbin_load(&config, result);
}

int sh7709_load_ce_msbin_from_manifest(uint32_t timeout_per_sector,
                                       ce_msbin_load_result *result)
{
    union {
        uint32_t alignment;
        uint8_t bytes[CE_BOOT_MANIFEST_SECTOR_SIZE];
    } manifest_sector;
    ce_boot_manifest manifest;
    uint32_t ram_end;
    int status;

    if (result == 0)
        return CE_MSBIN_EINVAL;

    status = sh7709_sdc_init(timeout_per_sector);
    if (status != SH7709_SDC_OK)
        return CE_MSBIN_EREAD;

    if (sh7709_sdc_read_sector(0u, manifest_sector.bytes,
                               timeout_per_sector) != SH7709_SDC_OK)
        return CE_MSBIN_EREAD;

    if (ce_boot_manifest_parse(manifest_sector.bytes, &manifest) != 0)
        return CE_MSBIN_EFORMAT;

    ram_end = manifest.ram_start + manifest.ram_size;
    if (manifest.ram_start < SH7709_SDRAM_P2_BASE ||
        ram_end > SH7709_SDRAM_P2_BASE + SH7709_CE_RAM_SIZE)
        return CE_MSBIN_EBOUNDS;

    return sh7709_load_ce_msbin(manifest.image_lba,
                                manifest.image_size_bytes,
                                manifest.ram_start,
                                manifest.ram_size,
                                timeout_per_sector,
                                result);
}
