#include <stdint.h>
#include <wasm_simd128.h>

void simd_apply_window(const float *in_pcm, const float *win, float *out_re, float *out_im, int n) {
    v128_t z = wasm_f32x4_splat(0.0f);
    for (int i = 0; i + 4 <= n; i += 4) {
        v128_t x = wasm_v128_load(&in_pcm[i]);
        v128_t w = wasm_v128_load(&win[i]);
        wasm_v128_store(&out_re[i], wasm_f32x4_mul(x, w));
        wasm_v128_store(&out_im[i], z);
    }
}

void simd_overlap_add(float *dst, float *norm_acc, const float *frame_re, const float *win, int n) {
    for (int i = 0; i + 4 <= n; i += 4) {
        v128_t d = wasm_v128_load(&dst[i]);
        v128_t f = wasm_v128_load(&frame_re[i]);
        v128_t w = wasm_v128_load(&win[i]);
        v128_t na = wasm_v128_load(&norm_acc[i]);
        wasm_v128_store(&dst[i], wasm_f32x4_add(d, wasm_f32x4_mul(f, w)));
        wasm_v128_store(&norm_acc[i], wasm_f32x4_add(na, wasm_f32x4_mul(w, w)));
    }
}

void simd_quantize_sat_i16(const float *in_pcm, int16_t *out_i16, int n) {
    v128_t scale = wasm_f32x4_splat(32767.0f);
    v128_t lo = wasm_f32x4_splat(-32767.0f);
    v128_t hi = wasm_f32x4_splat(32767.0f);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(&in_pcm[i]);
        v128_t sc = wasm_f32x4_min(wasm_f32x4_max(wasm_f32x4_mul(v, scale), lo), hi);
        v128_t iv = wasm_i32x4_trunc_sat_f32x4(sc);
        out_i16[i + 0] = (int16_t)wasm_i32x4_extract_lane(iv, 0);
        out_i16[i + 1] = (int16_t)wasm_i32x4_extract_lane(iv, 1);
        out_i16[i + 2] = (int16_t)wasm_i32x4_extract_lane(iv, 2);
        out_i16[i + 3] = (int16_t)wasm_i32x4_extract_lane(iv, 3);
    }
    for (; i < n; ++i) {
        float x = in_pcm[i] * 32767.0f;
        if (x > 32767.0f) x = 32767.0f;
        if (x < -32767.0f) x = -32767.0f;
        out_i16[i] = (int16_t)x;
    }
}
