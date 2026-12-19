#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>
#include "xxhash.h"

uint64_t dq_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

static inline float fp16_bits_to_f32(uint16_t h) {
    uint32_t sign = ((uint32_t)h & 0x8000u) << 16;
    uint32_t exp = ((uint32_t)h >> 10) & 0x1Fu;
    uint32_t mant = (uint32_t)h & 0x3FFu;
    uint32_t bits;
    if (exp == 0u) {
        if (mant == 0u) {
            bits = sign;
        } else {
            int32_t e = -14;
            while ((mant & 0x400u) == 0u) {
                mant <<= 1;
                e -= 1;
            }
            mant &= 0x3FFu;
            bits = sign | ((uint32_t)(e + 127) << 23) | (mant << 13);
        }
    } else if (exp == 31u) {
        bits = sign | 0x7F800000u | (mant << 13);
    } else {
        bits = sign | ((exp + 112u) << 23) | (mant << 13);
    }
    float out;
    __builtin_memcpy(&out, &bits, sizeof(float));
    return out;
}

static inline float hsum_f32x4(v128_t v) {
    float a0 = wasm_f32x4_extract_lane(v, 0);
    float a1 = wasm_f32x4_extract_lane(v, 1);
    float a2 = wasm_f32x4_extract_lane(v, 2);
    float a3 = wasm_f32x4_extract_lane(v, 3);
    return (a0 + a1) + (a2 + a3);
}

// Tail-recursive row evaluator for GPTQ int4 group-wise dequantize + matvec
static void dequant_gemv_rows_tail(const uint8_t *packed_w, const uint16_t *scales_fp16,
                                   const uint8_t *zeros_u8, const float *x, float *y,
                                   int32_t row, int32_t rows, int32_t cols, int32_t group_size) {
    if (row >= rows) return;

    // 16-entry signed/unsigned nibble LUT for relaxed_swizzle dequant verification
    const v128_t nibble_lut = wasm_i8x16_const(
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    );
    const v128_t mask_lo = wasm_i8x16_splat(0x0F);

    const int32_t num_groups = cols / group_size;
    const int32_t half_cols = cols >> 1;
    const int32_t half_group = group_size >> 1;

    const uint8_t *w_row = &packed_w[(size_t)row * (size_t)half_cols];
    const uint16_t *s_row = &scales_fp16[(size_t)row * (size_t)num_groups];
    const uint8_t *z_row = &zeros_u8[(size_t)row * (size_t)num_groups];

    float total = 0.0f;

    for (int32_t g = 0; g < num_groups; g++) {
        float scale = fp16_bits_to_f32(s_row[g]);
        int32_t zp = (int32_t)z_row[g];
        v128_t v_zp = wasm_i8x16_splat((int8_t)zp);
        v128_t v_scale = wasm_f32x4_splat(scale);
        v128_t grp_acc = wasm_f32x4_splat(0.0f);

        const uint8_t *wg = &w_row[(size_t)g * (size_t)half_group];
        const float *xg = &x[(size_t)g * (size_t)group_size];

        // Process 16 bytes = 32 int4 weights per SIMD step when group_size >= 32
        int32_t b = 0;
        for (; b + 16 <= half_group; b += 16) {
            v128_t raw = wasm_v128_load(&wg[b]);
            v128_t lo_n = wasm_v128_and(raw, mask_lo);
            v128_t hi_n = wasm_u8x16_shr(raw, 4);

            // Map via Wasm 3.0 relaxed swizzle LUT and subtract zero-point
            v128_t q_lo = wasm_i8x16_sub(wasm_i8x16_relaxed_swizzle(nibble_lut, lo_n), v_zp);
            v128_t q_hi = wasm_i8x16_sub(wasm_i8x16_relaxed_swizzle(nibble_lut, hi_n), v_zp);

            // Interleave even (lo) and odd (hi) lanes back into sequential order [0..31]
            v128_t q_0_15 = wasm_i8x16_shuffle(q_lo, q_hi,
                0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23);
            v128_t q_16_31 = wasm_i8x16_shuffle(q_lo, q_hi,
                8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31);

            // Widen i8x16 -> i16x8 -> i32x4 -> f32x4, scale, and relaxed FMA with x
            v128_t s01 = wasm_i16x8_extend_low_i8x16(q_0_15);
            v128_t s23 = wasm_i16x8_extend_high_i8x16(q_0_15);
            v128_t s45 = wasm_i16x8_extend_low_i8x16(q_16_31);
            v128_t s67 = wasm_i16x8_extend_high_i8x16(q_16_31);

            const float *xp = &xg[b * 2];
            v128_t f0 = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_i32x4_extend_low_i16x8(s01)), v_scale);
            grp_acc = wasm_f32x4_relaxed_madd(f0, wasm_v128_load(&xp[0]), grp_acc);

            v128_t f1 = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_i32x4_extend_high_i16x8(s01)), v_scale);
            grp_acc = wasm_f32x4_relaxed_madd(f1, wasm_v128_load(&xp[4]), grp_acc);

            v128_t f2 = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_i32x4_extend_low_i16x8(s23)), v_scale);
            grp_acc = wasm_f32x4_relaxed_madd(f2, wasm_v128_load(&xp[8]), grp_acc);

            v128_t f3 = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_i32x4_extend_high_i16x8(s23)), v_scale);
            grp_acc = wasm_f32x4_relaxed_madd(f3, wasm_v128_load(&xp[12]), grp_acc);

            v128_t f4 = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_i32x4_extend_low_i16x8(s45)), v_scale);
            grp_acc = wasm_f32x4_relaxed_madd(f4, wasm_v128_load(&xp[16]), grp_acc);

            v128_t f5 = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_i32x4_extend_high_i16x8(s45)), v_scale);
            grp_acc = wasm_f32x4_relaxed_madd(f5, wasm_v128_load(&xp[20]), grp_acc);

            v128_t f6 = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_i32x4_extend_low_i16x8(s67)), v_scale);
            grp_acc = wasm_f32x4_relaxed_madd(f6, wasm_v128_load(&xp[24]), grp_acc);

            v128_t f7 = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_i32x4_extend_high_i16x8(s67)), v_scale);
            grp_acc = wasm_f32x4_relaxed_madd(f7, wasm_v128_load(&xp[28]), grp_acc);
        }

        float s = hsum_f32x4(grp_acc);
        for (; b < half_group; b++) {
            uint8_t byte = wg[b];
            int32_t q0 = (int32_t)(byte & 0xFu) - zp;
            int32_t q1 = (int32_t)((byte >> 4) & 0xFu) - zp;
            s += ((float)q0 * scale) * xg[2 * b];
            s += ((float)q1 * scale) * xg[2 * b + 1];
        }
        total += s;
    }

    y[row] = total;

    __attribute__((musttail))
    return dequant_gemv_rows_tail(packed_w, scales_fp16, zeros_u8, x, y,
                                  row + 1, rows, cols, group_size);
}

void dq_int4_gemv(const uint8_t *packed_w, const uint16_t *scales_fp16,
                  const uint8_t *zeros_u8, const float *x, float *y,
                  int32_t rows, int32_t cols, int32_t group_size) {
    dequant_gemv_rows_tail(packed_w, scales_fp16, zeros_u8, x, y, 0, rows, cols, group_size);
}
