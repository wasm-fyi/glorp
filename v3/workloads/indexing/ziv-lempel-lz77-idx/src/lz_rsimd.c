#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Vectorized longest-common-prefix using SIMD128 + relaxed laneselect.
 */
uint32_t lz_match_lcp_rsimd(const uint8_t *a, const uint8_t *b, uint32_t max_len) {
    uint32_t i = 0;
    const v128_t zero_v = wasm_i8x16_const_splat(0);
    const v128_t ones_v = wasm_i8x16_const_splat(-1);
    while (i + 16u <= max_len) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t eq = wasm_i8x16_eq(va, vb);
        /* Relaxed laneselect builds mismatch mask deterministically from comparison lanes */
        v128_t diff_mask = wasm_i8x16_relaxed_laneselect(zero_v, ones_v, eq);
        uint32_t mm = (uint32_t)wasm_i8x16_bitmask(diff_mask);
        if (mm != 0u) {
            return i + (uint32_t)__builtin_ctz(mm);
        }
        i += 16u;
    }
    while (i < max_len && a[i] == b[i]) {
        i++;
    }
    return i;
}

/*
 * Relaxed-SIMD nibble popcount across bitvector words.
 */
uint32_t lz_bv_popcnt_rsimd(const uint32_t *words, uint32_t n_words) {
    const v128_t lut = wasm_i8x16_make(0, 1, 1, 2, 1, 2, 2, 3,
                                       1, 2, 2, 3, 2, 3, 3, 4);
    const v128_t low_mask = wasm_i8x16_splat(0x0F);
    uint32_t total = 0;
    uint32_t i = 0;
    while (i + 4u <= n_words) {
        v128_t v = wasm_v128_load(words + i);
        v128_t lo = wasm_v128_and(v, low_mask);
        v128_t hi = wasm_v128_and(wasm_u16x8_shr(v, 4), low_mask);
        v128_t c_lo = wasm_i8x16_relaxed_swizzle(lut, lo);
        v128_t c_hi = wasm_i8x16_relaxed_swizzle(lut, hi);
        v128_t s8 = wasm_i8x16_add(c_lo, c_hi);
        v128_t s16 = wasm_i16x8_add(wasm_u16x8_extend_low_u8x16(s8),
                                    wasm_u16x8_extend_high_u8x16(s8));
        v128_t s32 = wasm_i32x4_add(wasm_u32x4_extend_low_u16x8(s16),
                                    wasm_u32x4_extend_high_u16x8(s16));
        total += (uint32_t)wasm_i32x4_extract_lane(s32, 0) +
                 (uint32_t)wasm_i32x4_extract_lane(s32, 1) +
                 (uint32_t)wasm_i32x4_extract_lane(s32, 2) +
                 (uint32_t)wasm_i32x4_extract_lane(s32, 3);
        i += 4u;
    }
    for (; i < n_words; i++) {
        total += (uint32_t)__builtin_popcount(words[i]);
    }
    return total;
}
