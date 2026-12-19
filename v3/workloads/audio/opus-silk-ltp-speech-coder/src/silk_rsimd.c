#include <wasm_simd128.h>
#include <stdint.h>

/*
 * Compute lag-windowed autocorrelation r[0..order] over n samples (n multiple of 4)
 * using Wasm 3.0 f32x4.relaxed_madd.
 */
void silk_autocorr_rsimd(const float *x, int32_t n, int32_t order, float *r) {
    for (int32_t lag = 0; lag <= order; lag++) {
        v128_t acc = wasm_f32x4_splat(0.0f);
        int32_t limit = n - lag;
        int32_t i = 0;
        for (; i + 4 <= limit; i += 4) {
            v128_t vx0 = wasm_v128_load(&x[i]);
            v128_t vx1 = wasm_v128_load(&x[i + lag]);
            acc = wasm_f32x4_relaxed_madd(vx0, vx1, acc);
        }
        float sum = wasm_f32x4_extract_lane(acc, 0) +
                    wasm_f32x4_extract_lane(acc, 1) +
                    wasm_f32x4_extract_lane(acc, 2) +
                    wasm_f32x4_extract_lane(acc, 3);
        for (; i < limit; i++) {
            sum += x[i] * x[i + lag];
        }
        /* White-noise floor + mild lag window for LPC stability */
        if (lag == 0) {
            sum = sum * 1.0001f + 1e-6f;
        } else {
            float lw = 1.0f - 0.00015f * (float)(lag * lag);
            sum *= lw;
        }
        r[lag] = sum;
    }
}

/*
 * Open-loop LTP pitch lag correlation and reference energy across [min_lag..max_lag].
 */
void silk_ltp_corr_rsimd(
    const float *target,
    const float *history_end,
    int32_t subfr_len,
    int32_t min_lag,
    int32_t max_lag,
    float *out_corr,
    float *out_energy
) {
    for (int32_t lag = min_lag; lag <= max_lag; lag++) {
        const float *ref = history_end - lag;
        v128_t acc_c = wasm_f32x4_splat(0.0f);
        v128_t acc_e = wasm_f32x4_splat(0.0f);
        int32_t i = 0;
        for (; i + 4 <= subfr_len; i += 4) {
            v128_t vt = wasm_v128_load(&target[i]);
            v128_t vr = wasm_v128_load(&ref[i]);
            acc_c = wasm_f32x4_relaxed_madd(vt, vr, acc_c);
            acc_e = wasm_f32x4_relaxed_madd(vr, vr, acc_e);
        }
        float c = wasm_f32x4_extract_lane(acc_c, 0) +
                  wasm_f32x4_extract_lane(acc_c, 1) +
                  wasm_f32x4_extract_lane(acc_c, 2) +
                  wasm_f32x4_extract_lane(acc_c, 3);
        float e = wasm_f32x4_extract_lane(acc_e, 0) +
                  wasm_f32x4_extract_lane(acc_e, 1) +
                  wasm_f32x4_extract_lane(acc_e, 2) +
                  wasm_f32x4_extract_lane(acc_e, 3);
        for (; i < subfr_len; i++) {
            c += target[i] * ref[i];
            e += ref[i] * ref[i];
        }
        int32_t idx = lag - min_lag;
        out_corr[idx] = c;
        out_energy[idx] = e + 1e-6f;
    }
}

/*
 * 16th-order LPC analysis / perceptual weighting dot-product kernel using relaxed_madd.
 * `buf` points to sample[n] with valid history buf[-16..-1].
 */
float silk_lpc_dot16_rsimd(const float *hist_rev, const float *a16) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int32_t k = 0; k < 16; k += 4) {
        v128_t vh = wasm_v128_load(&hist_rev[k]);
        v128_t va = wasm_v128_load(&a16[k]);
        acc = wasm_f32x4_relaxed_madd(vh, va, acc);
    }
    return wasm_f32x4_extract_lane(acc, 0) +
           wasm_f32x4_extract_lane(acc, 1) +
           wasm_f32x4_extract_lane(acc, 2) +
           wasm_f32x4_extract_lane(acc, 3);
}
