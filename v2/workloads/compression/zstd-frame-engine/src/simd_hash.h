#ifndef ZSTD_ENGINE_SIMD_HASH_H
#define ZSTD_ENGINE_SIMD_HASH_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint32_t match_hits;
    uint32_t repeat_offset_hits;
    uint32_t long_matches;
    uint32_t total_match_bytes;
    uint64_t hash_digest;
} SimdMatchStats;

/* SIMD128 4-way hash-chain & 3-repeat-offset LZ77 pre-analyzer */
SimdMatchStats simd_hash_chain_analyze(const uint8_t *data, size_t len);

/* SIMD128 16-byte vectorized bit-exact buffer comparator (returns 1 if equal) */
int simd_verify_equal(const uint8_t *a, const uint8_t *b, size_t len);

/* SIMD128 vectorized 16-byte lane hash accumulator folded into FNV-1a u64 */
uint64_t simd_mix_checksum(uint64_t h, const uint8_t *data, size_t len);

#endif
