#include "lsm.h"

/*
 * Cache-Line Blocked SIMD Bloom Filter (256-bit blocks, 6 hash probes).
 * Uses vendored XXH64 for double hashing and Wasm 3.0 Relaxed SIMD
 * (wasm_i32x4_relaxed_laneselect) for branchless lane mask checks.
 */

static inline void bloom_build_masks(uint64_t h1, uint64_t h2, uint32_t masks[8]) {
    for (int i = 0; i < 8; i++) masks[i] = 0;
    uint32_t a = (uint32_t)h1;
    uint32_t b = (uint32_t)(h2 | 1u);
    /* 6 bit probes distributed within the 256-bit (8 x 32-bit) cache block */
    for (int k = 0; k < 6; k++) {
        uint32_t bit = (a + (uint32_t)k * b) & 255u;
        masks[bit >> 5] |= (1u << (bit & 31u));
    }
}

void bloom_init(BloomFilter *bf, uint32_t expected_keys) {
    /* ~10 bits per key -> ~0.8% false positive rate */
    uint32_t nblk = (expected_keys * 10u + 255u) / 256u;
    if (nblk < 4u) nblk = 4u;
    /* Round up to power of two for fast bitmask indexing */
    uint32_t p2 = 4u;
    while (p2 < nblk) p2 <<= 1;
    bf->num_blocks = p2;
    bf->num_keys = 0;
    bf->words = (uint32_t *)glorp_calloc((size_t)p2 * LSM_BLOOM_WORDS_PER_BLK, sizeof(uint32_t));
}

void bloom_add(BloomFilter *bf, uint64_t key) {
    uint64_t h1 = XXH64(&key, sizeof(key), 0x9E3779B97F4A7C15ULL);
    uint64_t h2 = XXH64(&key, sizeof(key), 0xBF58476D1CE4E5B9ULL);
    uint32_t blk = (uint32_t)(h1 >> 32) & (bf->num_blocks - 1u);
    uint32_t *w = bf->words + (size_t)blk * LSM_BLOOM_WORDS_PER_BLK;

    uint32_t masks[8];
    bloom_build_masks(h1, h2, masks);

    v128_t lo = wasm_v128_load(&w[0]);
    v128_t hi = wasm_v128_load(&w[4]);
    v128_t mlo = wasm_v128_load(&masks[0]);
    v128_t mhi = wasm_v128_load(&masks[4]);
    wasm_v128_store(&w[0], wasm_v128_or(lo, mlo));
    wasm_v128_store(&w[4], wasm_v128_or(hi, mhi));
    bf->num_keys++;
}

bool bloom_may_contain(const BloomFilter *bf, uint64_t key) {
    if (!bf->words || bf->num_blocks == 0) return true;
    uint64_t h1 = XXH64(&key, sizeof(key), 0x9E3779B97F4A7C15ULL);
    uint64_t h2 = XXH64(&key, sizeof(key), 0xBF58476D1CE4E5B9ULL);
    uint32_t blk = (uint32_t)(h1 >> 32) & (bf->num_blocks - 1u);
    const uint32_t *w = bf->words + (size_t)blk * LSM_BLOOM_WORDS_PER_BLK;

    uint32_t masks[8];
    bloom_build_masks(h1, h2, masks);

    v128_t lo = wasm_v128_load(&w[0]);
    v128_t hi = wasm_v128_load(&w[4]);
    v128_t mlo = wasm_v128_load(&masks[0]);
    v128_t mhi = wasm_v128_load(&masks[4]);

    v128_t eq_lo = wasm_i32x4_eq(wasm_v128_and(lo, mlo), mlo);
    v128_t eq_hi = wasm_i32x4_eq(wasm_v128_and(hi, mhi), mhi);

    /* Combine both 4-lane equality masks via Wasm 3.0 relaxed_laneselect (canonical 0/-1 masks) */
    v128_t zero = wasm_i32x4_splat(0);
    v128_t both = wasm_i32x4_relaxed_laneselect(eq_hi, zero, eq_lo);
    return wasm_i32x4_all_true(both);
}
