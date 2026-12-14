#include "sh7709_sdc.h"

#include <stdio.h>
#include <string.h>

enum {
    MODE_IDLE = 0,
    MODE_READ_TOKEN,
    MODE_READ_DATA,
    MODE_READ_CRC,
    MODE_WRITE_TOKEN,
    MODE_WRITE_DATA,
    MODE_WRITE_CRC,
    MODE_WRITE_RESPONSE,
    MODE_WRITE_BUSY
};

static uint8_t rx_queue[8];
static uint32_t rx_length;
static uint32_t rx_position;
static uint8_t command_packet[6];
static uint32_t command_length;
static uint8_t data_mode;
static uint32_t data_position;
static uint32_t token_wait;
static uint32_t busy_wait;
static uint8_t app_command;
static uint8_t card_ready;
static uint32_t acmd41_count;
static uint32_t last_cmd17_argument;
static uint32_t last_cmd24_argument;
static uint8_t read_sector[SH7709_SDC_SECTOR_SIZE];
static uint8_t written_sector[SH7709_SDC_SECTOR_SIZE];
static uint8_t selected;
static uint8_t current_divider;
static uint8_t initial_divider;
static uint32_t command_count;
static uint32_t transfer_count;
static int model_error;

static void queue_bytes(const uint8_t *bytes, uint32_t count)
{
    uint32_t i;
    rx_length = count;
    rx_position = 0u;
    for (i = 0u; i < count; ++i)
        rx_queue[i] = bytes[i];
}

static void queue_r1(uint8_t value)
{
    queue_bytes(&value, 1u);
}

static void model_command(void)
{
    const uint8_t command = command_packet[0] & 0x3Fu;
    const uint32_t argument =
        ((uint32_t)command_packet[1] << 24) |
        ((uint32_t)command_packet[2] << 16) |
        ((uint32_t)command_packet[3] << 8) |
        (uint32_t)command_packet[4];
    uint8_t response[5];

    ++command_count;
    switch (command) {
    case 0: /* CMD0 GO_IDLE_STATE */
        card_ready = 0u;
        acmd41_count = 0u;
        app_command = 0u;
        queue_r1(0x01u);
        break;
    case 8: /* CMD8 SEND_IF_COND */
        response[0] = 0x01u;
        response[1] = 0x00u;
        response[2] = 0x00u;
        response[3] = 0x01u;
        response[4] = 0xAAu;
        queue_bytes(response, 5u);
        break;
    case 55: /* CMD55 APP_CMD prefix */
        app_command = 1u;
        queue_r1(card_ready ? 0x00u : 0x01u);
        break;
    case 41: /* ACMD41 SD_SEND_OP_COND */
        if (!app_command) {
            model_error = 1;
            queue_r1(0x04u);
        } else {
            app_command = 0u;
            ++acmd41_count;
            if (acmd41_count >= 2u)
                card_ready = 1u;
            queue_r1(card_ready ? 0x00u : 0x01u);
        }
        break;
    case 58: /* CMD58 READ_OCR */
        response[0] = 0x00u;
        response[1] = 0xC0u; /* power-up complete + CCS=1 (SDHC) */
        response[2] = 0xFFu;
        response[3] = 0x80u;
        response[4] = 0x00u;
        queue_bytes(response, 5u);
        break;
    case 16: /* CMD16 SET_BLOCKLEN */
        queue_r1(argument == 512u ? 0x00u : 0x40u);
        break;
    case 17: /* CMD17 READ_SINGLE_BLOCK */
        last_cmd17_argument = argument;
        data_position = 0u;
        token_wait = 1u;
        data_mode = MODE_READ_TOKEN;
        queue_r1(0x00u);
        break;
    case 24: /* CMD24 WRITE_SINGLE_BLOCK */
        last_cmd24_argument = argument;
        data_position = 0u;
        data_mode = MODE_WRITE_TOKEN;
        queue_r1(0x00u);
        break;
    default:
        queue_r1(0x04u);
        break;
    }
}

void sh7709_sdc_test_set_cs(uint8_t cs_n)
{
    selected = (uint8_t)(cs_n == 0u);
    if (!selected) {
        command_length = 0u;
        data_mode = MODE_IDLE;
        rx_length = 0u;
        rx_position = 0u;
    } else {
        command_length = 0u;
        data_mode = MODE_IDLE;
        rx_length = 0u;
        rx_position = 0u;
    }
}

void sh7709_sdc_test_set_divider(uint8_t divider)
{
    if (command_count == 0u && transfer_count == 0u)
        initial_divider = divider;
    current_divider = divider;
}

int sh7709_sdc_test_transfer(uint8_t tx, uint8_t *rx)
{
    if (rx == 0)
        return -1;
    ++transfer_count;
    *rx = 0xFFu;

    if (!selected)
        return 0;

    if (command_length != 0u) {
        command_packet[command_length++] = tx;
        if (command_length == 6u) {
            command_length = 0u;
            model_command();
        }
        return 0;
    }

    if (rx_position < rx_length) {
        *rx = rx_queue[rx_position++];
        return 0;
    }

    switch (data_mode) {
    case MODE_READ_TOKEN:
        if (token_wait != 0u) {
            --token_wait;
            *rx = 0xFFu;
        } else {
            *rx = 0xFEu;
            data_mode = MODE_READ_DATA;
            data_position = 0u;
        }
        return 0;
    case MODE_READ_DATA:
        *rx = read_sector[data_position++];
        if (data_position == SH7709_SDC_SECTOR_SIZE) {
            data_mode = MODE_READ_CRC;
            data_position = 0u;
        }
        return 0;
    case MODE_READ_CRC:
        *rx = 0xFFu;
        if (++data_position == 2u)
            data_mode = MODE_IDLE;
        return 0;
    case MODE_WRITE_TOKEN:
        if (tx == 0xFEu) {
            data_mode = MODE_WRITE_DATA;
            data_position = 0u;
        } else {
            model_error = 1;
        }
        return 0;
    case MODE_WRITE_DATA:
        written_sector[data_position++] = tx;
        if (data_position == SH7709_SDC_SECTOR_SIZE) {
            data_mode = MODE_WRITE_CRC;
            data_position = 0u;
        }
        return 0;
    case MODE_WRITE_CRC:
        if (++data_position == 2u) {
            data_mode = MODE_WRITE_RESPONSE;
        }
        return 0;
    case MODE_WRITE_RESPONSE:
        *rx = 0x05u; /* accepted data block */
        data_mode = MODE_WRITE_BUSY;
        busy_wait = 2u;
        return 0;
    case MODE_WRITE_BUSY:
        if (busy_wait != 0u) {
            --busy_wait;
            *rx = 0x00u;
        } else {
            *rx = 0xFFu;
            data_mode = MODE_IDLE;
        }
        return 0;
    default:
        if ((tx & 0xC0u) == 0x40u) {
            command_packet[0] = tx;
            command_length = 1u;
        }
        return 0;
    }
}

static int check(int condition, const char *message)
{
    if (condition)
        return 0;
    fprintf(stderr, "FAIL: %s\n", message);
    return 1;
}

int main(void)
{
    uint8_t readback[SH7709_SDC_SECTOR_SIZE];
    uint8_t write_data[SH7709_SDC_SECTOR_SIZE];
    uint32_t i;
    int failures = 0;
    int status;

    memset(read_sector, 0, sizeof(read_sector));
    memset(written_sector, 0, sizeof(written_sector));
    for (i = 0u; i < SH7709_SDC_SECTOR_SIZE; ++i) {
        read_sector[i] = (uint8_t)((i * 7u + 3u) & 0xFFu);
        write_data[i] = (uint8_t)((i * 11u + 0x5Au) & 0xFFu);
    }

    status = sh7709_sdc_init(10000u);
    failures += check(status == SH7709_SDC_OK, "SD v2 / SDHC initialisation");
    failures += check(initial_divider == 95u, "startup divider stays below the SD 400 kHz init limit");
    failures += check(current_divider == 2u, "fast divider selected after init");
    failures += check(command_count >= 6u, "card initialisation command sequence sent");
    failures += check(card_ready != 0u, "card reached transfer-ready state");

    status = sh7709_sdc_read_sector(0x1234u, readback, 10000u);
    failures += check(status == SH7709_SDC_OK, "single-sector read completed");
    failures += check(last_cmd17_argument == 0x1234u,
                      "SDHC read uses block addressing");
    failures += check(memcmp(readback, read_sector, sizeof(readback)) == 0,
                      "read data payload matches card buffer");

    status = sh7709_sdc_write_sector(0x2345u, write_data, 10000u);
    failures += check(status == SH7709_SDC_OK, "single-sector write completed");
    failures += check(last_cmd24_argument == 0x2345u,
                      "SDHC write uses block addressing");
    failures += check(memcmp(written_sector, write_data, sizeof(write_data)) == 0,
                      "write data payload reaches card");
    failures += check(model_error == 0, "protocol model saw no malformed command/data");
    failures += check(transfer_count > 1000u, "byte-wide SPI clocking exercised");

    if (failures != 0)
        return 1;

    printf("PASS: native SD SPI init (CMD0/CMD8/ACMD41/CMD58), SDHC block read/write and payload checks\n");
    return 0;
}
