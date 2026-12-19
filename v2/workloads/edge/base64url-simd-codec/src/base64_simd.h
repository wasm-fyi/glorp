#ifndef BASE64_SIMD_H
#define BASE64_SIMD_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef enum {
    B64_MODE_STD_PADDED = 0,
    B64_MODE_URL_UNPADDED = 1,
    B64_MODE_URL_PADDED = 2
} b64_mode_t;

/*
 * Encode `src[0..src_len-1]` into `dst`.
 * Returns exact output length in bytes (always <= b64_encoded_max_len(src_len)).
 * Requires dst to have at least b64_encoded_max_len(src_len) + 4 bytes capacity
 * (4 bytes tail slack for aligned/unaligned SIMD stores).
 */
size_t b64_encode_simd(const uint8_t *src, size_t src_len, uint8_t *dst, b64_mode_t mode);

/*
 * Decode `src[0..src_len-1]` into `dst` with strict alphabet validation,
 * canonical padding check, and strict non-zero unused trailing-bit rejection.
 * Returns decoded length in bytes, or (size_t)-1 on invalid input.
 * Requires dst to have at least src_len + 4 bytes capacity.
 */
size_t b64_decode_simd(const uint8_t *src, size_t src_len, uint8_t *dst, b64_mode_t mode);

/* Exact encoded byte length for mode and src_len. */
size_t b64_encoded_len(size_t src_len, b64_mode_t mode);

#endif /* BASE64_SIMD_H */
