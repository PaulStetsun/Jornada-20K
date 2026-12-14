#ifndef SH7709_MSBIN_LOADER_H
#define SH7709_MSBIN_LOADER_H

#include "ce_msbin_loader.h"

/*
 * Load one contiguous Windows CE B000FF image from the onboard microSD
 * card into the selected SH-3 RAM alias. timeout_per_sector is passed to
 * the bounded native SD sector-read routine for every sector.
 *
 * The caller must configure the CE image/BSP for the supplied RAM window.
 * This routine returns the entry point; it does not jump into the kernel.
 */
int sh7709_load_ce_msbin(uint32_t first_lba,
                         uint32_t file_size_bytes,
                         uint32_t ram_start,
                         uint32_t ram_size,
                         uint32_t timeout_per_sector,
                         ce_msbin_load_result *result);

/* Initialise the onboard SD card, read the sector-zero JCEBOOT1 manifest and load NK.BIN. */
int sh7709_load_ce_msbin_from_manifest(uint32_t timeout_per_sector,
                                       ce_msbin_load_result *result);

#endif
