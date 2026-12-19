#include <wasm_simd128.h>
#include <stdint.h>

// Counts revealed, flagged, and unknown tiles across the board using 128-bit SIMD
void simd_board_summary(const int8_t *clues, const uint8_t *flags, int n,
                        int *out_revealed, int *out_flagged, int *out_unknown) {
    v128_t neg1 = wasm_i8x16_splat(-1);
    v128_t one = wasm_i8x16_splat(1);
    int rev = 0, flg = 0, unk = 0;
    int i = 0;
    for (; i + 15 < n; i += 16) {
        v128_t c = wasm_v128_load(clues + i);
        v128_t f = wasm_v128_load(flags + i);

        v128_t is_unrev = wasm_v128_and(wasm_i8x16_eq(c, neg1), one);
        v128_t is_rev = wasm_i8x16_sub(one, is_unrev);
        v128_t is_flg = wasm_v128_and(f, one);
        v128_t is_unk = wasm_v128_and(is_unrev, wasm_i8x16_sub(one, is_flg));

        v128_t r16 = wasm_u16x8_extadd_pairwise_u8x16(is_rev);
        v128_t r32 = wasm_u32x4_extadd_pairwise_u16x8(r16);
        rev += wasm_i32x4_extract_lane(r32, 0) + wasm_i32x4_extract_lane(r32, 1)
             + wasm_i32x4_extract_lane(r32, 2) + wasm_i32x4_extract_lane(r32, 3);

        v128_t f16 = wasm_u16x8_extadd_pairwise_u8x16(is_flg);
        v128_t f32 = wasm_u32x4_extadd_pairwise_u16x8(f16);
        flg += wasm_i32x4_extract_lane(f32, 0) + wasm_i32x4_extract_lane(f32, 1)
             + wasm_i32x4_extract_lane(f32, 2) + wasm_i32x4_extract_lane(f32, 3);

        v128_t u16 = wasm_u16x8_extadd_pairwise_u8x16(is_unk);
        v128_t u32 = wasm_u32x4_extadd_pairwise_u16x8(u16);
        unk += wasm_i32x4_extract_lane(u32, 0) + wasm_i32x4_extract_lane(u32, 1)
             + wasm_i32x4_extract_lane(u32, 2) + wasm_i32x4_extract_lane(u32, 3);
    }
    for (; i < n; i++) {
        if (clues[i] >= 0) rev++;
        else if (flags[i]) flg++;
        else unk++;
    }
    *out_revealed = rev;
    *out_flagged = flg;
    *out_unknown = unk;
}

// SIMD f64x2 polynomial convolution step: dst[base + j] += mult * src[j]
void simd_poly_mul_add(double *dst, const double *src, int len, double mult) {
    v128_t vm = wasm_f64x2_splat(mult);
    int j = 0;
    for (; j + 1 < len; j += 2) {
        v128_t vd = wasm_v128_load(dst + j);
        v128_t vs = wasm_v128_load(src + j);
        wasm_v128_store(dst + j, wasm_f64x2_add(vd, wasm_f64x2_mul(vm, vs)));
    }
    if (j < len) {
        dst[j] += mult * src[j];
    }
}
