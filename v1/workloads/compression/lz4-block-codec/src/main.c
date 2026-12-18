#include <stdint.h>
#include "lz4.h"
#include "corpus.h"

#define BLOCK_CAPACITY 16384
#define COMP_CAPACITY  (BLOCK_CAPACITY + (BLOCK_CAPACITY / 255) + 64)
#define NUM_BLOCKS     6

static lz4_state_t g_lz4_state;
static uint8_t g_input_buf[BLOCK_CAPACITY];
static uint8_t g_comp_buf[COMP_CAPACITY];
static uint8_t g_decomp_buf[BLOCK_CAPACITY];

static uint32_t crc32_update(uint32_t crc, const uint8_t *data, uint32_t len) {
    uint32_t c = ~crc;
    for (uint32_t i = 0; i < len; ++i) {
        c ^= (uint32_t)data[i];
        for (int bit = 0; bit < 8; ++bit) {
            uint32_t mask = (uint32_t)(-(int32_t)(c & 1u));
            c = (c >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~c;
}

static uint64_t fnv1a_update(uint64_t hash, const uint8_t *data, uint32_t len) {
    uint64_t h = hash;
    for (uint32_t i = 0; i < len; ++i) {
        h ^= (uint64_t)data[i];
        h *= 1099511628211ULL;
    }
    return h;
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    uint32_t comp_crc = 0u;
    uint32_t decomp_crc = 0u;
    uint64_t comp_fnv = 14695981039346656037ULL;
    uint64_t decomp_fnv = 14695981039346656037ULL;
    uint64_t total_in = 0ULL;
    uint64_t total_comp = 0ULL;

    for (uint32_t b = 0; b < NUM_BLOCKS; ++b) {
        uint32_t in_len = generate_telemetry_block(g_input_buf, BLOCK_CAPACITY, b + 1u);

        int32_t comp_len = lz4_compress_block(
            &g_lz4_state,
            g_input_buf,
            (int32_t)in_len,
            g_comp_buf,
            COMP_CAPACITY
        );
        if (comp_len <= 0) {
            return 0xDEAD000100000000ULL | (uint64_t)(uint32_t)(-comp_len);
        }

        /* Clear decomp buffer prefix to ensure decompression writes every byte. */
        for (uint32_t i = 0; i < in_len; ++i) {
            g_decomp_buf[i] = 0xAAu;
        }

        int32_t decomp_len = lz4_decompress_block(
            g_comp_buf,
            comp_len,
            g_decomp_buf,
            BLOCK_CAPACITY
        );
        if (decomp_len != (int32_t)in_len) {
            return 0xDEAD000200000000ULL | (uint64_t)(uint32_t)decomp_len;
        }

        /* Strict byte-for-byte round-trip check. */
        for (uint32_t i = 0; i < in_len; ++i) {
            if (g_decomp_buf[i] != g_input_buf[i]) {
                return 0xDEAD000300000000ULL | ((uint64_t)b << 16) | (uint64_t)i;
            }
        }

        comp_crc = crc32_update(comp_crc, g_comp_buf, (uint32_t)comp_len);
        decomp_crc = crc32_update(decomp_crc, g_decomp_buf, in_len);
        comp_fnv = fnv1a_update(comp_fnv, g_comp_buf, (uint32_t)comp_len);
        decomp_fnv = fnv1a_update(decomp_fnv, g_decomp_buf, in_len);

        total_in += (uint64_t)in_len;
        total_comp += (uint64_t)comp_len;
    }

    uint64_t digest = comp_fnv ^ ((decomp_fnv << 13) | (decomp_fnv >> 51));
    digest ^= ((uint64_t)comp_crc << 32) | (uint64_t)decomp_crc;
    digest ^= (total_comp << 20) ^ total_in;
    return digest;
}
