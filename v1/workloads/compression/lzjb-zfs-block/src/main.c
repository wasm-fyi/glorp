#include <stdint.h>
#include "lzjb.h"
#include "corpus.h"

static lzjb_stats_t g_stats;
static uint8_t g_src[LZJB_BLOCK_SIZE];
static uint8_t g_dst[LZJB_BLOCK_SIZE];
static uint8_t g_rec[LZJB_BLOCK_SIZE];

static inline uint64_t fnv1a_bytes(uint64_t h, const uint8_t *data, size_t len) {
    for (size_t i = 0; i < len; ++i) {
        h ^= (uint64_t)data[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static inline uint64_t fnv1a_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)v;
    h *= 1099511628211ULL;
    return h;
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    g_stats.match_count = 0;
    g_stats.literal_count = 0;
    g_stats.max_len_matches = 0;
    g_stats.incompressible_fallbacks = 0;

    uint64_t hash = 14695981039346656037ULL;

    for (uint32_t p = 0; p < 4u; ++p) {
        generate_zfs_block(p, g_src);

        for (uint32_t i = 0; i < LZJB_BLOCK_SIZE; ++i) {
            g_dst[i] = 0u;
            g_rec[i] = 0x5Au;
        }

        size_t comp_len = lzjb_compress(&g_stats, g_src, g_dst, LZJB_BLOCK_SIZE, LZJB_BLOCK_SIZE);
        if (comp_len == 0u || comp_len > LZJB_BLOCK_SIZE) {
            return 0xDEAD000100000000ULL | p;
        }

        if (lzjb_decompress(g_dst, g_rec, comp_len, LZJB_BLOCK_SIZE) != 0) {
            return 0xDEAD000200000000ULL | p;
        }

        for (uint32_t i = 0; i < LZJB_BLOCK_SIZE; ++i) {
            if (g_rec[i] != g_src[i]) {
                return 0xDEAD000300000000ULL | i;
            }
        }

        hash = fnv1a_u32(hash, (uint32_t)comp_len);
        hash = fnv1a_bytes(hash, g_dst, comp_len);
        hash = fnv1a_bytes(hash, g_rec, LZJB_BLOCK_SIZE);
    }

    hash = fnv1a_u32(hash, g_stats.match_count);
    hash = fnv1a_u32(hash, g_stats.literal_count);
    hash = fnv1a_u32(hash, g_stats.max_len_matches);
    hash = fnv1a_u32(hash, g_stats.incompressible_fallbacks);
    return hash;
}
