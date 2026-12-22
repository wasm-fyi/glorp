#include "binlog_wire.h"
#include <wasm_simd128.h>

/* Popcount lookup for 4-bit nibbles via relaxed swizzle */
static const uint8_t NIBBLE_POPCNT[16] = {
    0, 1, 1, 2, 1, 2, 2, 3,
    1, 2, 2, 3, 2, 3, 3, 4
};

uint32_t simd_count_present_cols(const uint8_t *bitmap, size_t nbytes) {
    v128_t lut = wasm_v128_load(NIBBLE_POPCNT);
    v128_t mask0f = wasm_i8x16_splat(0x0F);
    v128_t acc = wasm_i32x4_splat(0);

    uint8_t tmp[16] = {0};
    size_t copy_n = nbytes < 16 ? nbytes : 16;
    for (size_t i = 0; i < copy_n; i++) tmp[i] = bitmap[i];

    v128_t v = wasm_v128_load(tmp);
    v128_t lo = wasm_v128_and(v, mask0f);
    v128_t hi = wasm_v128_and(wasm_u8x16_shr(v, 4), mask0f);

    /* Relaxed swizzle: indices are guaranteed in 0..15 */
    v128_t c_lo = wasm_i8x16_relaxed_swizzle(lut, lo);
    v128_t c_hi = wasm_i8x16_relaxed_swizzle(lut, hi);
    v128_t sum_b = wasm_i8x16_add(c_lo, c_hi);

    /* Dot with all-1s i7x16 vector to accumulate 4x i32 partial sums */
    v128_t ones = wasm_i8x16_splat(1);
    acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sum_b, ones, acc);

    return (uint32_t)(wasm_i32x4_extract_lane(acc, 0) +
                      wasm_i32x4_extract_lane(acc, 1) +
                      wasm_i32x4_extract_lane(acc, 2) +
                      wasm_i32x4_extract_lane(acc, 3));
}

uint64_t simd_fold_row_bitmaps(const uint8_t *present_bits, const uint8_t *null_bits,
                               const uint8_t *row_bytes, size_t row_len, uint32_t seed) {
    uint8_t p16[16] = {0};
    uint8_t n16[16] = {0};
    for (int i = 0; i < 16; i++) {
        p16[i] = present_bits[i & 1];
        n16[i] = null_bits[i & 1];
    }
    v128_t vp = wasm_v128_load(p16);
    v128_t vn = wasm_v128_load(n16);
    /* Expand the bitmap difference to a full mask in each byte lane. */
    v128_t lane_mask = wasm_i8x16_shr(wasm_i8x16_shl(wasm_v128_xor(vp, vn), 7), 7);
    v128_t weights = wasm_i8x16_make(3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59);
    v128_t acc = wasm_i32x4_splat((int32_t)seed);

    size_t off = 0;
    while (off + 16 <= row_len) {
        v128_t chunk = wasm_v128_load(row_bytes + off);
        v128_t mixed = wasm_i8x16_relaxed_laneselect(chunk, wasm_v128_xor(chunk, vp), lane_mask);
        v128_t folded = wasm_i8x16_relaxed_swizzle(mixed, wasm_v128_and(chunk, wasm_i8x16_splat(0x0F)));
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(folded, weights, acc);
        off += 16;
    }

    if (off < row_len) {
        uint8_t tail[16] = {0};
        for (size_t i = 0; off + i < row_len; i++) tail[i] = row_bytes[off + i];
        v128_t chunk = wasm_v128_load(tail);
        v128_t mixed = wasm_i8x16_relaxed_laneselect(chunk, vn, lane_mask);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(mixed, weights, acc);
    }

    uint64_t lo = (uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc, 0) ^
                  ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc, 1) << 32);
    uint64_t hi = (uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc, 2) ^
                  ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc, 3) << 32);
    return lo ^ (hi * 0x9e3779b97f4a7c15ULL);
}
