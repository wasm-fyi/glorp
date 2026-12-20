#ifndef GLORP_LZ4_H
#define GLORP_LZ4_H

#include <stddef.h>
#include <stdint.h>

#define LZ4_HASH_LOG 12
#define LZ4_HASH_SIZE (1u << LZ4_HASH_LOG) /* 4096 entries */
#define LZ4_MIN_MATCH 4
#define LZ4_MAX_DISTANCE 65535
#define LZ4_MFLIMIT 12
#define LZ4_LAST_LITERALS 5

typedef struct {
    uint16_t hash_table[LZ4_HASH_SIZE];
} lz4_state_t;

/*
 * Compress `src` of length `src_len` into `dst` (capacity `dst_cap`) using
 * standard LZ4 block format.
 * Returns compressed byte length (> 0) on success, or -1 on error/overflow.
 */
int32_t lz4_compress_block(
    lz4_state_t *state,
    const uint8_t *src,
    int32_t src_len,
    uint8_t *dst,
    int32_t dst_cap
);

/*
 * Decompress standard LZ4 block `src` of length `src_len` into `dst`
 * (capacity `dst_cap`).
 * Returns decompressed byte length on success, or negative error code.
 */
int32_t lz4_decompress_block(
    const uint8_t *src,
    int32_t src_len,
    uint8_t *dst,
    int32_t dst_cap
);

/* Worst-case compressed block size bound per LZ4 specification. */
static inline int32_t lz4_compress_bound(int32_t input_size) {
    return input_size + (input_size / 255) + 16;
}

#endif /* GLORP_LZ4_H */
