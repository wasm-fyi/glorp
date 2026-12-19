#include "glorp_shim.h"
#include "png_filter.h"
#include "miniz.h"
#include <string.h>

static void synthesize_rgba_image(uint8_t *rgba, uint32_t width, uint32_t height, int variant) {
    for (uint32_t y = 0; y < height; y++) {
        for (uint32_t x = 0; x < width; x++) {
            uint8_t *px = rgba + ((size_t)y * width + x) * 4u;
            if (variant == 0) {
                /* Smooth multi-channel diagonal gradient + radial pulse (favors Paeth/Avg) */
                int dx = (int)x - (int)(width / 2);
                int dy = (int)y - (int)(height / 2);
                uint32_t r2 = (uint32_t)(dx * dx + dy * dy);
                px[0] = (uint8_t)((x * 2 + y) & 0xFF);
                px[1] = (uint8_t)((y * 3 + (r2 >> 5)) & 0xFF);
                px[2] = (uint8_t)(((x ^ y) + (r2 >> 4)) & 0xFF);
                px[3] = (r2 < (width * width) / 5) ? 255 : (uint8_t)(255 - ((r2 >> 4) & 0x7F));
            } else if (variant == 1) {
                /* Sharp horizontal/vertical UI regions (favors Sub/Up) */
                uint32_t band = (y >> 4) & 3;
                if (band == 0) {
                    px[0] = 24; px[1] = 48; px[2] = 96; px[3] = 255;
                } else if (band == 1) {
                    px[0] = (uint8_t)(x * 4); px[1] = 180; px[2] = 60; px[3] = 255;
                } else if ((x & 15) < 8) {
                    px[0] = 240; px[1] = 240; px[2] = 245; px[3] = 255;
                } else {
                    px[0] = 30; px[1] = (uint8_t)(y * 2); px[2] = 120; px[3] = 220;
                }
            } else {
                /* Procedural value-noise + wave texture */
                uint32_t h = (x * 73856093u) ^ (y * 19349663u);
                h ^= h >> 13;
                h *= 1274126177u;
                uint8_t base = (uint8_t)(((x * 5 + y * 7) >> 1) & 0xFF);
                px[0] = (uint8_t)(base + ((h >> 24) & 0x1F));
                px[1] = (uint8_t)((base ^ 0x55) + ((h >> 16) & 0x1F));
                px[2] = (uint8_t)((255 - base) + ((h >> 8) & 0x1F));
                px[3] = 255;
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint32_t width = 128;
    const uint32_t height = 128;
    const size_t raw_size = (size_t)width * height * 4u;
    const size_t filtered_size = (size_t)height * ((size_t)width * 4u + 1u);

    uint8_t *rgba = (uint8_t *)glorp_malloc(raw_size);
    uint8_t *filtered = (uint8_t *)glorp_malloc(filtered_size);
    uint8_t *inflated = (uint8_t *)glorp_malloc(filtered_size);
    uint8_t *decoded = (uint8_t *)glorp_malloc(raw_size);

    uint64_t h = glorp_fnv1a64_init();

    for (int variant = 0; variant < 3; variant++) {
        synthesize_rgba_image(rgba, width, height, variant);

        uint32_t filter_counts[5] = {0};
        png_filter_encode_rgba_simd(rgba, width, height, filtered, filter_counts);

        for (int f = 0; f < 5; f++) {
            h = glorp_fnv1a64_u64(h, filter_counts[f]);
        }

        /* Compress PNG scanline stream with real miniz zlib DEFLATE */
        size_t comp_len = 0;
        void *comp_buf = tdefl_compress_mem_to_heap(
            filtered,
            filtered_size,
            &comp_len,
            TDEFL_WRITE_ZLIB_HEADER | 128
        );
        if (!comp_buf || comp_len == 0) {
            return 0xDEAD0001ULL;
        }

        /* Compute PNG-style chunk CRC32 via miniz */
        uint32_t crc = (uint32_t)mz_crc32(MZ_CRC32_INIT, (const mz_uint8 *)comp_buf, comp_len);
        h = glorp_fnv1a64_u64(h, (uint64_t)comp_len);
        h = glorp_fnv1a64_u64(h, (uint64_t)crc);

        /* Inflate back with miniz */
        size_t out_len = filtered_size;
        void *decomp_buf = tinfl_decompress_mem_to_heap(
            comp_buf,
            comp_len,
            &out_len,
            TINFL_FLAG_PARSE_ZLIB_HEADER
        );
        if (!decomp_buf || out_len != filtered_size) {
            return 0xDEAD0002ULL;
        }
        memcpy(inflated, decomp_buf, filtered_size);
        mz_free(comp_buf);
        mz_free(decomp_buf);

        /* Reconstruct RGBA rows via simd128 PNG inverse filters */
        if (png_filter_decode_rgba_simd(inflated, width, height, decoded) != 0) {
            return 0xDEAD0003ULL;
        }

        if (memcmp(rgba, decoded, raw_size) != 0) {
            return 0xDEAD0004ULL;
        }

        h = glorp_fnv1a64_bytes(h, decoded, raw_size);
    }

    return h;
}
