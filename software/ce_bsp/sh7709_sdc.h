#ifndef SH7709S_NATIVE_SD_H
#define SH7709S_NATIVE_SD_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* SH-3 P2 alias of the BSC-attached native microSD SPI host. */
#define SH7709_SDC_BASE       ((uintptr_t)0xA4000200u)
#define SH7709_SDC_DATA       0x00u
#define SH7709_SDC_CONTROL    0x04u
#define SH7709_SDC_STATUS     0x08u
#define SH7709_SDC_DIVIDER    0x0Cu

#define SH7709_SDC_STATUS_BUSY     0x01u
#define SH7709_SDC_STATUS_OVERRUN  0x02u
#define SH7709_SDC_CS_ACTIVE       0u
#define SH7709_SDC_CS_INACTIVE     1u
#define SH7709_SDC_SECTOR_SIZE     512u

typedef enum sh7709_sdc_result {
    SH7709_SDC_OK = 0,
    SH7709_SDC_EINVAL = -1,
    SH7709_SDC_ETIMEOUT = -2,
    SH7709_SDC_EDEVICE = -3,
    SH7709_SDC_EBUSY = -4,
    SH7709_SDC_ENOINIT = -5
} sh7709_sdc_result;

/*
 * Initialise a native SPI-mode SD card in the onboard Tang Nano 20K slot.
 * The routine supports SD v1, SD v2 and SDHC cards, then raises the SPI
 * clock from the 400–500 kHz identification rate to the configured fast rate.
 * timeout is a bounded polling count, not milliseconds.
 */
int sh7709_sdc_init(uint32_t timeout);

/* Read or write one 512-byte sector from the native microSD card. */
int sh7709_sdc_read_sector(uint32_t lba, void *buffer, uint32_t timeout);
int sh7709_sdc_write_sector(uint32_t lba, const void *buffer, uint32_t timeout);

#ifdef __cplusplus
}
#endif

#endif
