#include "sh7709_sdc.h"

#define SDC_REG8(offset) \
    (*(volatile uint8_t *)(SH7709_SDC_BASE + (uintptr_t)(offset)))
#define SDC_FIFO32 \
    (*(volatile uint32_t *)(SH7709_SDC_BASE + (uintptr_t)SH7709_SDC_DATA))

static void sdc_write_lba(uint32_t lba)
{
    SDC_REG8(SH7709_SDC_LBA0) = (uint8_t)(lba >> 0);
    SDC_REG8(SH7709_SDC_LBA1) = (uint8_t)(lba >> 8);
    SDC_REG8(SH7709_SDC_LBA2) = (uint8_t)(lba >> 16);
    SDC_REG8(SH7709_SDC_LBA3) = (uint8_t)(lba >> 24);
    SDC_REG8(SH7709_SDC_SECTOR_COUNT) = 1u;
}

static int sdc_wait_data(uint32_t timeout)
{
    if (timeout == 0u)
        return SH7709_SDC_ETIMEOUT;

    while (timeout-- != 0u) {
        const uint8_t status = SDC_REG8(SH7709_SDC_CMD_STATUS);

        if ((status & SH7709_SDC_STATUS_ERROR) != 0u)
            return SH7709_SDC_EDEVICE;

        if ((status & SH7709_SDC_STATUS_BUSY) == 0u &&
            (status & SH7709_SDC_STATUS_DRQ) != 0u)
            return SH7709_SDC_OK;
    }

    return SH7709_SDC_ETIMEOUT;
}

static int sdc_buffer_valid(const void *buffer)
{
    return buffer != 0 && (((uintptr_t)buffer & (uintptr_t)3u) == 0u);
}

int sh7709_sdc_select_drive(uint8_t drive)
{
    if (drive > 1u)
        return SH7709_SDC_EINVAL;

    if ((SDC_REG8(SH7709_SDC_CMD_STATUS) & SH7709_SDC_STATUS_BUSY) != 0u)
        return SH7709_SDC_EBUSY;

    SDC_REG8(SH7709_SDC_DRIVE) = drive;
    return SH7709_SDC_OK;
}

int sh7709_sdc_read_sector(uint32_t lba, void *buffer, uint32_t timeout)
{
    uint32_t *words;
    uint32_t i;
    int result;

    if (!sdc_buffer_valid(buffer))
        return SH7709_SDC_EINVAL;

    sdc_write_lba(lba);
    SDC_REG8(SH7709_SDC_CMD_STATUS) = SH7709_SDC_CMD_READ;

    result = sdc_wait_data(timeout);
    if (result != SH7709_SDC_OK)
        return result;

    words = (uint32_t *)buffer;
    for (i = 0u; i < (SH7709_SDC_SECTOR_SIZE / sizeof(uint32_t)); ++i)
        words[i] = SDC_FIFO32;

    return SH7709_SDC_OK;
}

int sh7709_sdc_write_sector(uint32_t lba, const void *buffer, uint32_t timeout)
{
    const uint32_t *words;
    uint32_t i;
    int result;

    if (!sdc_buffer_valid(buffer))
        return SH7709_SDC_EINVAL;

    if ((SDC_REG8(SH7709_SDC_CMD_STATUS) & SH7709_SDC_STATUS_BUSY) != 0u)
        return SH7709_SDC_EBUSY;

    /* Reset also rewinds the CPU FIFO pointer before filling the sector. */
    SDC_REG8(SH7709_SDC_CMD_STATUS) = SH7709_SDC_CMD_RESET;

    words = (const uint32_t *)buffer;
    for (i = 0u; i < (SH7709_SDC_SECTOR_SIZE / sizeof(uint32_t)); ++i)
        SDC_FIFO32 = words[i];

    sdc_write_lba(lba);
    SDC_REG8(SH7709_SDC_CMD_STATUS) = SH7709_SDC_CMD_WRITE;

    result = sdc_wait_data(timeout);
    return result;
}
