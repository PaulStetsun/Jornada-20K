#include "ce_msbin_loader.h"

#include <stdio.h>
#include <string.h>

#define DISK_LBA_BASE  32u
#define RAM_BASE       0x00002000u
#define RAM_SIZE       0x00001000u
#define IMAGE_MAX      1024u

typedef struct test_context {
    uint8_t disk[2][CE_MSBIN_SECTOR_SIZE];
    uint8_t ram[RAM_SIZE];
    uint8_t image[IMAGE_MAX];
    uint32_t image_size;
    uint32_t read_calls;
    uint32_t fail_lba;
} test_context;

static void append_u32(test_context *ctx, uint32_t value)
{
    ctx->image[ctx->image_size++] = (uint8_t)(value >> 0);
    ctx->image[ctx->image_size++] = (uint8_t)(value >> 8);
    ctx->image[ctx->image_size++] = (uint8_t)(value >> 16);
    ctx->image[ctx->image_size++] = (uint8_t)(value >> 24);
}

static void append_record(test_context *ctx,
                          uint32_t address,
                          const uint8_t *data,
                          uint32_t length)
{
    uint32_t i;
    uint32_t checksum = 0;

    for (i = 0; i < length; ++i)
        checksum += data[i];

    append_u32(ctx, address);
    append_u32(ctx, length);
    append_u32(ctx, checksum);
    memcpy(&ctx->image[ctx->image_size], data, length);
    ctx->image_size += length;
}

static int prepare_image(test_context *ctx)
{
    uint8_t first[496];
    uint8_t second[16];
    uint32_t i;

    memset(ctx, 0, sizeof(*ctx));
    ctx->fail_lba = 0xFFFFFFFFu;

    for (i = 0; i < sizeof(first); ++i)
        first[i] = (uint8_t)(i * 3u + 1u);
    for (i = 0; i < sizeof(second); ++i)
        second[i] = (uint8_t)(0xA0u + i);

    /* 7-byte B000FF signature, least address, image span. */
    memcpy(&ctx->image[ctx->image_size], "B000FF\n", 7u);
    ctx->image_size += 7u;
    append_u32(ctx, RAM_BASE);
    append_u32(ctx, 512u);

    /* The second record header starts after byte 512 of the file stream. */
    append_record(ctx, RAM_BASE, first, sizeof(first));
    append_record(ctx, RAM_BASE + 496u, second, sizeof(second));

    /* Mandatory final execution-address record. */
    append_u32(ctx, 0u);
    append_u32(ctx, RAM_BASE);
    append_u32(ctx, 0u);

    if (ctx->image_size != 563u)
        return -1;

    memset(ctx->disk, 0xFF, sizeof(ctx->disk));
    memcpy(ctx->disk, ctx->image, ctx->image_size);
    return 0;
}

static int test_read_sector(void *opaque,
                            uint32_t lba,
                            uint8_t sector[CE_MSBIN_SECTOR_SIZE])
{
    test_context *ctx = (test_context *)opaque;
    uint32_t index;

    ++ctx->read_calls;
    if (lba == ctx->fail_lba || lba < DISK_LBA_BASE)
        return -1;

    index = lba - DISK_LBA_BASE;
    if (index >= 2u)
        return -1;

    memcpy(sector, ctx->disk[index], CE_MSBIN_SECTOR_SIZE);
    return 0;
}

static int test_write_memory(void *opaque,
                             uint32_t address,
                             const uint8_t *data,
                             uint32_t length)
{
    test_context *ctx = (test_context *)opaque;
    uint32_t offset;

    if (address < RAM_BASE)
        return -1;
    offset = address - RAM_BASE;
    if (offset > RAM_SIZE || length > RAM_SIZE - offset)
        return -1;

    memcpy(&ctx->ram[offset], data, length);
    return 0;
}

static ce_msbin_load_config make_config(test_context *ctx,
                                        uint32_t ram_size,
                                        uint32_t file_size)
{
    ce_msbin_load_config config;

    config.context = ctx;
    config.read_sector = test_read_sector;
    config.write_memory = test_write_memory;
    config.first_lba = DISK_LBA_BASE;
    config.file_size_bytes = file_size;
    config.ram_start = RAM_BASE;
    config.ram_size = ram_size;
    return config;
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
    test_context ctx;
    ce_msbin_load_config config;
    ce_msbin_load_result result;
    uint32_t i;
    int failures = 0;
    int status;

    if (prepare_image(&ctx) != 0)
        return 2;

    config = make_config(&ctx, RAM_SIZE, ctx.image_size);
    memset(&result, 0, sizeof(result));
    status = ce_msbin_load(&config, &result);
    failures += check(status == CE_MSBIN_OK, "valid image should load");
    failures += check(result.entry_point == RAM_BASE, "entry point");
    failures += check(result.image_start == RAM_BASE && result.image_span == 512u,
                      "image header range");
    failures += check(result.segment_count == 2u && result.bytes_written == 512u,
                      "segment totals");
    failures += check(ctx.read_calls == 2u, "two disk sectors should be read");

    for (i = 0; i < 512u; ++i) {
        const uint8_t expected =
            (i < 496u) ? (uint8_t)(i * 3u + 1u) : (uint8_t)(0xA0u + i - 496u);
        failures += check(ctx.ram[i] == expected,
                          "loaded bytes match the source image");
    }

    /* Corrupt the first record payload without updating its checksum. */
    if (prepare_image(&ctx) != 0) return 2;
    ctx.disk[0][27u + 100u] ^= 0x80u;
    config = make_config(&ctx, RAM_SIZE, ctx.image_size);
    status = ce_msbin_load(&config, &result);
    failures += check(status == CE_MSBIN_ECHECKSUM,
                      "bad record checksum must be rejected");

    /* The second segment ends exactly at RAM_BASE+0x200. */
    if (prepare_image(&ctx) != 0) return 2;
    config = make_config(&ctx, 511u, ctx.image_size);
    status = ce_msbin_load(&config, &result);
    failures += check(status == CE_MSBIN_EBOUNDS,
                      "segment beyond configured RAM must be rejected");

    if (prepare_image(&ctx) != 0) return 2;
    ctx.fail_lba = DISK_LBA_BASE + 1u;
    config = make_config(&ctx, RAM_SIZE, ctx.image_size);
    status = ce_msbin_load(&config, &result);
    failures += check(status == CE_MSBIN_EREAD,
                      "sector read failure must propagate");

    if (prepare_image(&ctx) != 0) return 2;
    config = make_config(&ctx, RAM_SIZE, ctx.image_size - 1u);
    status = ce_msbin_load(&config, &result);
    failures += check(status == CE_MSBIN_EFORMAT,
                      "truncated execution record must be rejected");

    if (failures != 0)
        return 1;

    printf("PASS: SH-3 MSBIN streaming loader, sector boundary, checksum, RAM bounds and I/O errors\n");
    return 0;
}
