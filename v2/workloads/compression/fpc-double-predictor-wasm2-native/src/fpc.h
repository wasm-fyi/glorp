#ifndef FPC_H
#define FPC_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

/* Standard 64K-entry FPC hash tables (2^16 entries each = 1 MiB total). */
#define FPC_TABLE_BITS 16u
#define FPC_TABLE_SIZE (1u << FPC_TABLE_BITS)
#define FPC_TABLE_MASK (FPC_TABLE_SIZE - 1u)

typedef struct {
    uint64_t *fcm;
    uint64_t *dfcm;
    uint32_t hash1;
    uint32_t hash2;
    uint64_t last_val;
} FpcState;

typedef struct {
    uint64_t total_doubles;
    uint64_t compressed_bytes;
    uint64_t fcm_selected;
    uint64_t dfcm_selected;
    uint64_t exact_matches;
    uint64_t zero_byte_hist[9];
} FpcStats;

FpcState *fpc_create(void);
void fpc_reset(FpcState *st);
void fpc_destroy(FpcState *st);

/*
 * Compresses `count` IEEE-754 doubles into `out_buf` (capacity `out_cap` bytes).
 * Format:
 *   [4-byte LE count]
 *   followed by pair-wise blocks:
 *     1-byte paired 4-bit header: (hdr0 << 4) | hdr1
 *       where hdr_i = (pred_bit << 3) | nz_code (0..7 -> {0,1,2,3,5,6,7,8} residual bytes)
 *     followed by residual bytes of d0 (LSB-first) and d1 (LSB-first, if pair has 2nd item).
 * Returns compressed byte length, or 0 on error.
 */
size_t fpc_compress(
    FpcState *st,
    const double *input,
    size_t count,
    uint8_t *out_buf,
    size_t out_cap,
    FpcStats *stats_out
);

/*
 * Decompresses an FPC-compressed buffer into `output` (capacity `out_cap` doubles).
 * Returns number of decoded doubles, or 0 on malformed stream.
 */
size_t fpc_decompress(
    FpcState *st,
    const uint8_t *in_buf,
    size_t in_len,
    double *output,
    size_t out_cap
);

#endif /* FPC_H */
