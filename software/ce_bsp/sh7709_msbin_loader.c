#include "sh7709_msbin_loader.h"
#include "sh7709_sdc.h"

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
