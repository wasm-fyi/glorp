#include "polyphase_simd.h"
#include <wasm_simd128.h>

static inline uint64_t fnv1a_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)(v & 0xFFu); h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 8) & 0xFFu); h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 16) & 0xFFu); h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 24) & 0xFFu); h *= 1099511628211ULL;
    return h;
}

float polyphase4x_true_peak_simd(
    const float* samples,
    int32_t len,
    const float* coeffs_4x12,
    float* delay_12,
    float clip_thresh,
    uint32_t* clip_count_out,
    uint64_t* acc_hash
) {
    v128_t c[12];
    for (int k = 0; k < 12; k++) {
        c[k] = wasm_v128_load(coeffs_4x12 + k * 4);
    }

    v128_t v_peak = wasm_f32x4_splat(0.0f);
    v128_t v_thresh = wasm_f32x4_splat(clip_thresh);
    uint32_t clips = 0;
    uint64_t h = *acc_hash;

    for (int32_t n = 0; n < len; n++) {
        // Shift 12-tap delay line
        for (int k = 11; k > 0; k--) {
            delay_12[k] = delay_12[k - 1];
        }
        delay_12[0] = samples[n];

        // Compute all 4 interpolated phases simultaneously in SIMD128
        v128_t acc = wasm_f32x4_splat(0.0f);
        for (int k = 0; k < 12; k++) {
            v128_t xk = wasm_f32x4_splat(delay_12[k]);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(xk, c[k]));
        }

        v128_t abs_acc = wasm_f32x4_abs(acc);
        v_peak = wasm_f32x4_max(v_peak, abs_acc);

        v128_t over = wasm_f32x4_gt(abs_acc, v_thresh);
        int mask = wasm_i32x4_bitmask(over);
        if (mask) {
            clips += (uint32_t)__builtin_popcount((unsigned)mask);
        }

        if ((n & 7) == 0) {
            float p0 = wasm_f32x4_extract_lane(acc, 0);
            float p2 = wasm_f32x4_extract_lane(acc, 2);
            int32_t q0 = (int32_t)(p0 * 32768.0f);
            int32_t q2 = (int32_t)(p2 * 32768.0f);
            h = fnv1a_u32(h, (uint32_t)(q0 ^ (q2 << 13)));
        }
    }

    float p0 = wasm_f32x4_extract_lane(v_peak, 0);
    float p1 = wasm_f32x4_extract_lane(v_peak, 1);
    float p2 = wasm_f32x4_extract_lane(v_peak, 2);
    float p3 = wasm_f32x4_extract_lane(v_peak, 3);
    float m01 = p0 > p1 ? p0 : p1;
    float m23 = p2 > p3 ? p2 : p3;

    *clip_count_out = clips;
    *acc_hash = h;
    return m01 > m23 ? m01 : m23;
}
