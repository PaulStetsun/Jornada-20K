#ifndef SH7709S_COMPANION_SDC_H
#define SH7709S_COMPANION_SDC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* SH-3 P2 alias for the FPGA Companion sector controller. */
#define SH7709_SDC_BASE          ((uintptr_t)0xA4000200u)
#define SH7709_SDC_CMD_STATUS    0x00u
#define SH7709_SDC_DRIVE         0x04u
#define SH7709_SDC_LBA0          0x08u
#define SH7709_SDC_LBA1          0x0Cu
#define SH7709_SDC_LBA2          0x10u
#define SH7709_SDC_LBA3          0x14u
#define SH7709_SDC_SECTOR_COUNT  0x18u
#define SH7709_SDC_DATA          0x1Cu

#define SH7709_SDC_STATUS_BUSY   0x01u
#define SH7709_SDC_STATUS_DRQ    0x02u
#define SH7709_SDC_STATUS_ERROR  0x04u
#define SH7709_SDC_STATUS_WRITE  0x08u
#define SH7709_SDC_STATUS_PENDING 0x10u

#define SH7709_SDC_CMD_READ      0x01u
#define SH7709_SDC_CMD_WRITE     0x02u
#define SH7709_SDC_CMD_RESET     0x03u

#define SH7709_SDC_SECTOR_SIZE   512u

typedef enum sh7709_sdc_result {
    SH7709_SDC_OK = 0,
    SH7709_SDC_EINVAL = -1,
    SH7709_SDC_ETIMEOUT = -2,
    SH7709_SDC_EDEVICE = -3,
    SH7709_SDC_EBUSY = -4
} sh7709_sdc_result;

/*
 * Transfers exactly one 512-byte sector. The caller must pass a 4-byte
 * aligned buffer. timeout is a bounded poll count, not a time in ms.
 *
 * The controller accepts one sector per command; callers implement
 * multi-sector I/O by incrementing LBA and repeating this function.
 */
int sh7709_sdc_read_sector(uint32_t lba, void *buffer, uint32_t timeout);
int sh7709_sdc_write_sector(uint32_t lba, const void *buffer, uint32_t timeout);

/* Select image 0 (A:) or image 1 (D:). Returns EBUSY while a transfer runs. */
int sh7709_sdc_select_drive(uint8_t drive);

#ifdef __cplusplus
}
#endif

#endif
