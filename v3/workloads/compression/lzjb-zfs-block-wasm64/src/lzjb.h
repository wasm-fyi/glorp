#ifndef LZJB_H
#define LZJB_H

#include <stdint.h>
#include <stddef.h>

#define LZJB_BLOCK_SIZE   4096u
#define LZJB_MATCH_BITS   6u
#define LZJB_MATCH_MIN    3u
#define LZJB_MATCH_MAX    ((1u << LZJB_MATCH_BITS) + (LZJB_MATCH_MIN - 1u)) /* 66 */
#define LZJB_OFFSET_MASK  ((1u << (16u - LZJB_MATCH_BITS)) - 1u) /* 1023 (10 bits) */
#define LZJB_LEMPEL_SIZE  1024u
#define LZJB_BITMAP_BYTES 64u   /* 512 tokens per bitmap header */
#define LZJB_CHUNK_TOKENS (LZJB_BITMAP_BYTES * 8u)

typedef struct {
    uint16_t lempel[LZJB_LEMPEL_SIZE];
    uint32_t match_count;
    uint32_t literal_count;
    uint32_t max_len_matches;
    uint32_t incompressible_fallbacks;
} lzjb_stats_t;

/*
 * Compresses a storage block using LZJB with 64-byte bitmap headers.
 * If compressed size >= s_len, writes uncompressed fallback (copies src to dst)
 * and returns s_len, matching ZFS block compression semantics.
 */
size_t lzjb_compress(
    lzjb_stats_t *stats,
    const uint8_t *src,
    uint8_t *dst,
    size_t s_len,
    size_t d_len
);

/*
 * Decompresses `s_len` bytes produced by lzjb_compress into `dst` (expected `d_len` bytes).
 * Returns 0 on success, -1 on bounds/format error.
 */
int lzjb_decompress(
    const uint8_t *src,
    uint8_t *dst,
    size_t s_len,
    size_t d_len
);

#endif /* LZJB_H */
