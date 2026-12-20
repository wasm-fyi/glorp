#include <stdint.h>
#include <wasm_simd128.h>

/*
 * SIMD128-accelerated 4x4 RGBA8 block squared-error (SSE) evaluator.
 * Processes 16 RGBA8 texels (64 bytes) in 4 iterations of 16 bytes using
 * Wasm 2.0 SIMD128 i16x8 extension, subtraction, and i32x4.dot_i16x8_s.
 */
uint32_t astc_block_rgba_sse_simd(const uint8_t *orig, const uint8_t *dec) {
    v128_t acc = wasm_i32x4_splat(0);
    for (int i = 0; i < 64; i += 16) {
        v128_t a = wasm_v128_load(orig + i);
        v128_t b = wasm_v128_load(dec + i);

        v128_t a_lo = wasm_u16x8_extend_low_u8x16(a);
        v128_t b_lo = wasm_u16x8_extend_low_u8x16(b);
        v128_t d_lo = wasm_i16x8_sub(a_lo, b_lo);
        acc = wasm_i32x4_add(acc, wasm_i32x4_dot_i16x8(d_lo, d_lo));

        v128_t a_hi = wasm_u16x8_extend_high_u8x16(a);
        v128_t b_hi = wasm_u16x8_extend_high_u8x16(b);
        v128_t d_hi = wasm_i16x8_sub(a_hi, b_hi);
        acc = wasm_i32x4_add(acc, wasm_i32x4_dot_i16x8(d_hi, d_hi));
    }

    uint32_t s0 = wasm_u32x4_extract_lane(acc, 0);
    uint32_t s1 = wasm_u32x4_extract_lane(acc, 1);
    uint32_t s2 = wasm_u32x4_extract_lane(acc, 2);
    uint32_t s3 = wasm_u32x4_extract_lane(acc, 3);
    return s0 + s1 + s2 + s3;
}

/*
 * SIMD128-accelerated 4x4 block linear interpolation:
 * Given 16 weights w[0..15] in [0..64] and two RGBA8 endpoints e0, e1,
 * computes exact ASTC decoded texels: ((e0*(64-w) + e1*w + 32) >> 6).
 */
void astc_interp_block_simd(
    const uint8_t *weights16,
    const uint8_t *e0_rgba,
    const uint8_t *e1_rgba,
    uint8_t *dst64
) {
    v128_t v_e0 = wasm_i32x4_make(e0_rgba[0], e0_rgba[1], e0_rgba[2], e0_rgba[3]);
    v128_t v_e1 = wasm_i32x4_make(e1_rgba[0], e1_rgba[1], e1_rgba[2], e1_rgba[3]);
    v128_t v_diff = wasm_i32x4_sub(v_e1, v_e0);
    v128_t v_base = wasm_i32x4_add(wasm_i32x4_shl(v_e0, 6), wasm_i32x4_splat(32));

    for (int i = 0; i < 16; ++i) {
        v128_t vw = wasm_i32x4_splat((int32_t)weights16[i]);
        v128_t v_res = wasm_i32x4_shr(wasm_i32x4_add(v_base, wasm_i32x4_mul(v_diff, vw)), 6);
        v128_t v_u16 = wasm_u16x8_narrow_i32x4(v_res, v_res);
        v128_t v_u8  = wasm_u8x16_narrow_i16x8(v_u16, v_u16);
        uint32_t packed = wasm_u32x4_extract_lane(v_u8, 0);
        uint32_t *out32 = (uint32_t *)(dst64 + i * 4);
        *out32 = packed;
    }
}
