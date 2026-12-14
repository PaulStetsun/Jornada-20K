#include "ce_msbin_loader.h"

typedef struct ce_msbin_stream {
    const ce_msbin_load_config *config;
    uint32_t position;
    uint32_t cached_sector_index;
    uint8_t sector[CE_MSBIN_SECTOR_SIZE];
    int sector_valid;
} ce_msbin_stream;

static const uint8_t ce_msbin_magic[CE_MSBIN_MAGIC_SIZE] = {
    (uint8_t)'B', (uint8_t)'0', (uint8_t)'0', (uint8_t)'0',
    (uint8_t)'F', (uint8_t)'F', (uint8_t)'\n'
};

static int ce_msbin_load_sector(ce_msbin_stream *stream)
{
    uint32_t sector_index;
    uint32_t lba;

    sector_index = stream->position / CE_MSBIN_SECTOR_SIZE;
    if (stream->sector_valid && stream->cached_sector_index == sector_index)
        return CE_MSBIN_OK;

    if (sector_index > 0xFFFFFFFFu - stream->config->first_lba)
        return CE_MSBIN_EBOUNDS;

    lba = stream->config->first_lba + sector_index;
    if (stream->config->read_sector(stream->config->context, lba,
                                    stream->sector) != 0)
        return CE_MSBIN_EREAD;

    stream->cached_sector_index = sector_index;
    stream->sector_valid = 1;
    return CE_MSBIN_OK;
}

static int ce_msbin_read_byte(ce_msbin_stream *stream, uint8_t *value)
{
    uint32_t offset;
    int status;

    if (value == 0 || stream->position >= stream->config->file_size_bytes)
        return CE_MSBIN_EFORMAT;

    status = ce_msbin_load_sector(stream);
    if (status != CE_MSBIN_OK)
        return status;

    offset = stream->position % CE_MSBIN_SECTOR_SIZE;
    *value = stream->sector[offset];
    ++stream->position;
    return CE_MSBIN_OK;
}

static int ce_msbin_read_u32(ce_msbin_stream *stream, uint32_t *value)
{
    uint8_t b0, b1, b2, b3;
    int status;

    status = ce_msbin_read_byte(stream, &b0);
    if (status != CE_MSBIN_OK) return status;
    status = ce_msbin_read_byte(stream, &b1);
    if (status != CE_MSBIN_OK) return status;
    status = ce_msbin_read_byte(stream, &b2);
    if (status != CE_MSBIN_OK) return status;
    status = ce_msbin_read_byte(stream, &b3);
    if (status != CE_MSBIN_OK) return status;

    *value = (uint32_t)b0 |
             ((uint32_t)b1 << 8) |
             ((uint32_t)b2 << 16) |
             ((uint32_t)b3 << 24);
    return CE_MSBIN_OK;
}

static int ce_msbin_read_payload(ce_msbin_stream *stream,
                                 uint32_t address,
                                 uint32_t length,
                                 uint32_t *checksum)
{
    uint32_t copied = 0;
    uint32_t sum = 0;

    while (copied < length) {
        uint32_t offset;
        uint32_t chunk;
        uint32_t i;
        int status;

        if (stream->position >= stream->config->file_size_bytes)
            return CE_MSBIN_EFORMAT;

        status = ce_msbin_load_sector(stream);
        if (status != CE_MSBIN_OK)
            return status;

        offset = stream->position % CE_MSBIN_SECTOR_SIZE;
        chunk = CE_MSBIN_SECTOR_SIZE - offset;
        if (chunk > length - copied)
            chunk = length - copied;

        if (stream->config->write_memory(stream->config->context,
                                         address + copied,
                                         &stream->sector[offset], chunk) != 0)
            return CE_MSBIN_EWRITE;

        for (i = 0; i < chunk; ++i)
            sum += stream->sector[offset + i];

        copied += chunk;
        stream->position += chunk;
    }

    *checksum = sum;
    return CE_MSBIN_OK;
}

int ce_msbin_load(const ce_msbin_load_config *config,
                  ce_msbin_load_result *result)
{
    ce_msbin_stream stream;
    uint32_t ram_end;
    uint32_t image_start;
    uint32_t image_span;
    uint32_t image_end;
    uint32_t lowest = 0xFFFFFFFFu;
    uint32_t highest = 0;
    uint32_t total_bytes = 0;
    uint32_t segment_count = 0;
    uint32_t entry_point = 0;
    int entry_point_seen = 0;
    int entry_point_covered = 0;
    uint32_t i;
    int status;

    if (config == 0 || result == 0 || config->read_sector == 0 ||
        config->write_memory == 0 || config->file_size_bytes < 27u ||
        config->ram_size == 0)
        return CE_MSBIN_EINVAL;

    ram_end = config->ram_start + config->ram_size;
    if (ram_end <= config->ram_start)
        return CE_MSBIN_EBOUNDS;

    /* A 32-bit LBA plus all sectors occupied by this file must not wrap. */
    {
        uint32_t sector_count =
            ((config->file_size_bytes - 1u) / CE_MSBIN_SECTOR_SIZE) + 1u;
        if (sector_count - 1u > 0xFFFFFFFFu - config->first_lba)
            return CE_MSBIN_EBOUNDS;
    }

    stream.config = config;
    stream.position = 0;
    stream.cached_sector_index = 0;
    stream.sector_valid = 0;

    for (i = 0; i < CE_MSBIN_MAGIC_SIZE; ++i) {
        uint8_t value;
        status = ce_msbin_read_byte(&stream, &value);
        if (status != CE_MSBIN_OK) return status;
        if (value != ce_msbin_magic[i])
            return CE_MSBIN_EFORMAT;
    }

    status = ce_msbin_read_u32(&stream, &image_start);
    if (status != CE_MSBIN_OK) return status;
    status = ce_msbin_read_u32(&stream, &image_span);
    if (status != CE_MSBIN_OK) return status;

    if (image_span == 0u || image_span > 0xFFFFFFFFu - image_start)
        return CE_MSBIN_EFORMAT;
    image_end = image_start + image_span;

    for (;;) {
        uint32_t address;
        uint32_t length;
        uint32_t expected_checksum;
        uint32_t actual_checksum;
        uint32_t end;

        if (stream.position >= config->file_size_bytes)
            return CE_MSBIN_EFORMAT;

        status = ce_msbin_read_u32(&stream, &address);
        if (status != CE_MSBIN_OK) return status;
        status = ce_msbin_read_u32(&stream, &length);
        if (status != CE_MSBIN_OK) return status;
        status = ce_msbin_read_u32(&stream, &expected_checksum);
        if (status != CE_MSBIN_OK) return status;

        /* The mandatory final record is {address=0, entry, checksum=0}. */
        if (address == 0u) {
            if (expected_checksum != 0u ||
                stream.position != config->file_size_bytes)
                return CE_MSBIN_EFORMAT;
            entry_point = length;
            entry_point_seen = 1;
            break;
        }

        if (length == 0u || length > 0xFFFFFFFFu - address)
            return CE_MSBIN_EFORMAT;
        end = address + length;

        if (address < image_start || end > image_end ||
            address < config->ram_start || end > ram_end)
            return CE_MSBIN_EBOUNDS;

        status = ce_msbin_read_payload(&stream, address, length,
                                       &actual_checksum);
        if (status != CE_MSBIN_OK) return status;
        if (actual_checksum != expected_checksum)
            return CE_MSBIN_ECHECKSUM;

        if (address < lowest) lowest = address;
        if (end > highest) highest = end;
        total_bytes += length;
        ++segment_count;
        if (segment_count == 0u || total_bytes < length)
            return CE_MSBIN_EFORMAT;
        if (address <= entry_point && entry_point < end)
            entry_point_covered = 1;
    }

    if (!entry_point_seen || segment_count == 0u ||
        lowest != image_start || highest != image_end)
        return CE_MSBIN_EFORMAT;

    if (entry_point < config->ram_start || entry_point >= ram_end ||
        (entry_point & 1u) != 0u || !entry_point_covered)
        return CE_MSBIN_EENTRY;

    result->entry_point = entry_point;
    result->image_start = image_start;
    result->image_span = image_span;
    result->segment_count = segment_count;
    result->bytes_written = total_bytes;
    return CE_MSBIN_OK;
}
