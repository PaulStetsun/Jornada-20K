#include "sh7709_sdc.h"

#ifdef SH7709_SDC_TEST
extern void sh7709_sdc_test_set_cs(uint8_t cs_n);
extern void sh7709_sdc_test_set_divider(uint8_t divider);
extern int sh7709_sdc_test_transfer(uint8_t tx, uint8_t *rx);
#define SDC_TEST_IO 1
#else
#define SDC_REG8(offset) \
    (*(volatile uint8_t *)(SH7709_SDC_BASE + (uintptr_t)(offset)))
#endif

#define SD_CMD0       0u
#define SD_CMD8       8u
#define SD_CMD16      16u
#define SD_CMD17      17u
#define SD_CMD24      24u
#define SD_CMD55      55u
#define SD_CMD58      58u
#define SD_ACMD41     41u

#define SD_R1_IDLE        0x01u
#define SD_R1_ILLEGAL     0x04u
#define SD_TOKEN_START    0xFEu
#define SD_TOKEN_ACCEPTED 0x05u

#define SD_DIV_SLOW  63u
#define SD_DIV_FAST  2u
#define SD_CMD_RETRIES 1000u
#define SD_STATE_INITIALISED 0x01u
#define SD_STATE_HIGH_CAPACITY 0x02u

/*
 * The boot ROM has no C runtime to clear .bss or initialise .data. Keep the
 * tiny card state in the reserved loader workspace immediately after the
 * handoff-result structure (0xAC7F0000..0xAC7F0013). The CE image is limited
 * to 0xAC000000..0xAC7EFFFF, so this location is not part of the loaded image.
 */
#ifdef SDC_TEST_IO
static uint32_t sdc_test_state;
#define SDC_STATE_WORD sdc_test_state
#else
#define SDC_STATE_WORD (*(volatile uint32_t *)(uintptr_t)0xAC7F0020u)
#endif

#ifndef SDC_TEST_IO
static int sdc_wait_idle(uint32_t timeout)
{
    if (timeout == 0u)
        return SH7709_SDC_ETIMEOUT;

    while (timeout-- != 0u) {
        const uint8_t status = SDC_REG8(SH7709_SDC_STATUS);
        if ((status & SH7709_SDC_STATUS_BUSY) == 0u) {
            if ((status & SH7709_SDC_STATUS_OVERRUN) != 0u) {
                SDC_REG8(SH7709_SDC_STATUS) = SH7709_SDC_STATUS_OVERRUN;
                return SH7709_SDC_EBUSY;
            }
            return SH7709_SDC_OK;
        }
    }
    return SH7709_SDC_ETIMEOUT;
}
#endif

static void sdc_set_cs(uint8_t cs_n)
{
#ifdef SDC_TEST_IO
    sh7709_sdc_test_set_cs(cs_n);
#else
    SDC_REG8(SH7709_SDC_CONTROL) = cs_n ? SH7709_SDC_CS_INACTIVE
                                        : SH7709_SDC_CS_ACTIVE;
#endif
}

static void sdc_set_divider(uint8_t divider)
{
#ifdef SDC_TEST_IO
    sh7709_sdc_test_set_divider(divider);
#else
    SDC_REG8(SH7709_SDC_DIVIDER) = divider;
#endif
}

static int sdc_spi_transfer(uint8_t tx, uint8_t *rx, uint32_t timeout)
{
    int status;

    if (rx == 0)
        return SH7709_SDC_EINVAL;
#ifdef SDC_TEST_IO
    (void)timeout;
    status = sh7709_sdc_test_transfer(tx, rx);
    return status == 0 ? SH7709_SDC_OK : SH7709_SDC_EDEVICE;
#else
    status = sdc_wait_idle(timeout);
    if (status != SH7709_SDC_OK)
        return status;

    SDC_REG8(SH7709_SDC_DATA) = tx;
    status = sdc_wait_idle(timeout);
    if (status != SH7709_SDC_OK)
        return status;

    *rx = SDC_REG8(SH7709_SDC_DATA);
    return SH7709_SDC_OK;
#endif
}

static int sdc_spi_byte(uint8_t tx, uint8_t *rx, uint32_t timeout)
{
    uint8_t ignored;
    if (rx == 0)
        rx = &ignored;
    return sdc_spi_transfer(tx, rx, timeout);
}

static void sdc_deselect(uint32_t timeout)
{
    uint8_t ignored;
    sdc_set_cs(1u);
    (void)sdc_spi_byte(0xFFu, &ignored, timeout);
}

static int sdc_command(uint8_t command,
                       uint32_t argument,
                       uint8_t crc,
                       uint8_t *r1,
                       uint32_t timeout)
{
    uint8_t response;
    uint32_t i;
    int status;

    if (r1 == 0)
        return SH7709_SDC_EINVAL;

    sdc_set_cs(0u);
    status = sdc_spi_byte((uint8_t)(0x40u | command), &response, timeout);
    if (status != SH7709_SDC_OK) return status;
    status = sdc_spi_byte((uint8_t)(argument >> 24), &response, timeout);
    if (status != SH7709_SDC_OK) return status;
    status = sdc_spi_byte((uint8_t)(argument >> 16), &response, timeout);
    if (status != SH7709_SDC_OK) return status;
    status = sdc_spi_byte((uint8_t)(argument >> 8), &response, timeout);
    if (status != SH7709_SDC_OK) return status;
    status = sdc_spi_byte((uint8_t)argument, &response, timeout);
    if (status != SH7709_SDC_OK) return status;
    status = sdc_spi_byte(crc, &response, timeout);
    if (status != SH7709_SDC_OK) return status;

    for (i = 0u; i < 8u; ++i) {
        status = sdc_spi_byte(0xFFu, &response, timeout);
        if (status != SH7709_SDC_OK) return status;
        if ((response & 0x80u) == 0u) {
            *r1 = response;
            return SH7709_SDC_OK; /* CS intentionally remains asserted. */
        }
    }
    return SH7709_SDC_ETIMEOUT;
}

static int sdc_read_extra(uint8_t *data, uint32_t length, uint32_t timeout)
{
    uint32_t i;
    int status;
    if (data == 0 && length != 0u)
        return SH7709_SDC_EINVAL;
    for (i = 0u; i < length; ++i) {
        status = sdc_spi_byte(0xFFu, &data[i], timeout);
        if (status != SH7709_SDC_OK)
            return status;
    }
    return SH7709_SDC_OK;
}

static int sdc_block_argument(uint32_t lba, uint32_t *argument)
{
    if (argument == 0)
        return SH7709_SDC_EINVAL;
    if (((SDC_STATE_WORD & SD_STATE_HIGH_CAPACITY) != 0u)) {
        *argument = lba;
        return SH7709_SDC_OK;
    }
    if (lba > 0x007FFFFFu)
        return SH7709_SDC_EINVAL; /* byte-addressed SDSC sector would overflow */
    *argument = lba << 9;
    return SH7709_SDC_OK;
}

int sh7709_sdc_init(uint32_t timeout)
{
    uint8_t r1;
    uint8_t r7[4];
    uint8_t ocr[4];
    uint32_t attempt;
    int status;
    int version2 = 0;
    int ready = 0;

    SDC_STATE_WORD = 0u;
    if (timeout == 0u)
        return SH7709_SDC_EINVAL;

    sdc_set_cs(1u);
    sdc_set_divider(SD_DIV_SLOW);

    /* At least 74 idle clocks with CS high before the first command. */
    for (attempt = 0u; attempt < 10u; ++attempt) {
        uint8_t ignored;
        status = sdc_spi_byte(0xFFu, &ignored, timeout);
        if (status != SH7709_SDC_OK)
            return status;
    }

    status = sdc_command(SD_CMD0, 0u, 0x95u, &r1, timeout);
    if (status != SH7709_SDC_OK) {
        sdc_deselect(timeout);
        return status;
    }
    sdc_deselect(timeout);
    if (r1 != SD_R1_IDLE)
        return SH7709_SDC_EDEVICE;

    status = sdc_command(SD_CMD8, 0x000001AAu, 0x87u, &r1, timeout);
    if (status != SH7709_SDC_OK) {
        sdc_deselect(timeout);
        return status;
    }
    if ((r1 & SD_R1_ILLEGAL) == 0u) {
        status = sdc_read_extra(r7, sizeof(r7), timeout);
        sdc_deselect(timeout);
        if (status != SH7709_SDC_OK)
            return status;
        if (r1 != SD_R1_IDLE || r7[2] != 0x01u || r7[3] != 0xAAu)
            return SH7709_SDC_EDEVICE;
        version2 = 1;
    } else {
        sdc_deselect(timeout);
        if (r1 != (SD_R1_IDLE | SD_R1_ILLEGAL))
            return SH7709_SDC_EDEVICE;
    }

    for (attempt = 0u; attempt < SD_CMD_RETRIES; ++attempt) {
        status = sdc_command(SD_CMD55, 0u, 0xFFu, &r1, timeout);
        sdc_deselect(timeout);
        if (status != SH7709_SDC_OK)
            return status;
        if (r1 > SD_R1_IDLE)
            return SH7709_SDC_EDEVICE;

        status = sdc_command(SD_ACMD41,
                             version2 ? 0x40000000u : 0u,
                             0xFFu, &r1, timeout);
        sdc_deselect(timeout);
        if (status != SH7709_SDC_OK)
            return status;
        if (r1 == 0u) {
            ready = 1;
            break;
        }
        if (r1 != SD_R1_IDLE)
            return SH7709_SDC_EDEVICE;
    }
    if (!ready)
        return SH7709_SDC_ETIMEOUT;

    status = sdc_command(SD_CMD58, 0u, 0xFFu, &r1, timeout);
    if (status != SH7709_SDC_OK) {
        sdc_deselect(timeout);
        return status;
    }
    if (r1 != 0u) {
        sdc_deselect(timeout);
        return SH7709_SDC_EDEVICE;
    }
    status = sdc_read_extra(ocr, sizeof(ocr), timeout);
    sdc_deselect(timeout);
    if (status != SH7709_SDC_OK)
        return status;

    if (version2 && ((ocr[0] & 0x40u) != 0u))
        SDC_STATE_WORD |= SD_STATE_HIGH_CAPACITY;
    if ((SDC_STATE_WORD & SD_STATE_HIGH_CAPACITY) == 0u) {
        status = sdc_command(SD_CMD16, SH7709_SDC_SECTOR_SIZE,
                             0xFFu, &r1, timeout);
        sdc_deselect(timeout);
        if (status != SH7709_SDC_OK)
            return status;
        if (r1 != 0u)
            return SH7709_SDC_EDEVICE;
    }

    sdc_set_divider(SD_DIV_FAST);
    SDC_STATE_WORD |= SD_STATE_INITIALISED;
    return SH7709_SDC_OK;
}

int sh7709_sdc_read_sector(uint32_t lba, void *buffer, uint32_t timeout)
{
    uint8_t *bytes = (uint8_t *)buffer;
    uint8_t r1;
    uint8_t token = 0xFFu;
    uint32_t argument;
    uint32_t i;
    int status;

    if (buffer == 0 || timeout == 0u)
        return SH7709_SDC_EINVAL;
    if ((SDC_STATE_WORD & SD_STATE_INITIALISED) == 0u)
        return SH7709_SDC_ENOINIT;

    status = sdc_block_argument(lba, &argument);
    if (status != SH7709_SDC_OK)
        return status;

    status = sdc_command(SD_CMD17, argument, 0xFFu, &r1, timeout);
    if (status != SH7709_SDC_OK) {
        sdc_deselect(timeout);
        return status;
    }
    if (r1 != 0u) {
        sdc_deselect(timeout);
        return SH7709_SDC_EDEVICE;
    }

    for (i = 0u; i < timeout; ++i) {
        status = sdc_spi_byte(0xFFu, &token, timeout);
        if (status != SH7709_SDC_OK) {
            sdc_deselect(timeout);
            return status;
        }
        if (token == SD_TOKEN_START)
            break;
        if (token != 0xFFu) {
            sdc_deselect(timeout);
            return SH7709_SDC_EDEVICE;
        }
    }
    if (token != SD_TOKEN_START) {
        sdc_deselect(timeout);
        return SH7709_SDC_ETIMEOUT;
    }

    for (i = 0u; i < SH7709_SDC_SECTOR_SIZE; ++i) {
        status = sdc_spi_byte(0xFFu, &bytes[i], timeout);
        if (status != SH7709_SDC_OK) {
            sdc_deselect(timeout);
            return status;
        }
    }
    /* CRC is disabled in SPI mode; consume the card's two CRC bytes. */
    status = sdc_spi_byte(0xFFu, &token, timeout);
    if (status == SH7709_SDC_OK)
        status = sdc_spi_byte(0xFFu, &token, timeout);
    sdc_deselect(timeout);
    return status;
}

int sh7709_sdc_write_sector(uint32_t lba,
                            const void *buffer,
                            uint32_t timeout)
{
    const uint8_t *bytes = (const uint8_t *)buffer;
    uint8_t r1;
    uint8_t response;
    uint8_t card_status = 0u;
    uint32_t argument;
    uint32_t i;
    int status;

    if (buffer == 0 || timeout == 0u)
        return SH7709_SDC_EINVAL;
    if ((SDC_STATE_WORD & SD_STATE_INITIALISED) == 0u)
        return SH7709_SDC_ENOINIT;

    status = sdc_block_argument(lba, &argument);
    if (status != SH7709_SDC_OK)
        return status;

    status = sdc_command(SD_CMD24, argument, 0xFFu, &r1, timeout);
    if (status != SH7709_SDC_OK) {
        sdc_deselect(timeout);
        return status;
    }
    if (r1 != 0u) {
        sdc_deselect(timeout);
        return SH7709_SDC_EDEVICE;
    }

    status = sdc_spi_byte(SD_TOKEN_START, &response, timeout);
    for (i = 0u; status == SH7709_SDC_OK &&
                 i < SH7709_SDC_SECTOR_SIZE; ++i)
        status = sdc_spi_byte(bytes[i], &response, timeout);
    if (status == SH7709_SDC_OK)
        status = sdc_spi_byte(0xFFu, &response, timeout);
    if (status == SH7709_SDC_OK)
        status = sdc_spi_byte(0xFFu, &response, timeout);
    if (status == SH7709_SDC_OK)
        status = sdc_spi_byte(0xFFu, &response, timeout);

    if (status != SH7709_SDC_OK) {
        sdc_deselect(timeout);
        return status;
    }
    if ((response & 0x1Fu) != SD_TOKEN_ACCEPTED) {
        sdc_deselect(timeout);
        return SH7709_SDC_EDEVICE;
    }

    for (i = 0u; i < timeout; ++i) {
        status = sdc_spi_byte(0xFFu, &card_status, timeout);
        if (status != SH7709_SDC_OK) {
            sdc_deselect(timeout);
            return status;
        }
        if (card_status == 0xFFu)
            break;
    }
    sdc_deselect(timeout);
    return card_status == 0xFFu ? SH7709_SDC_OK : SH7709_SDC_ETIMEOUT;
}
