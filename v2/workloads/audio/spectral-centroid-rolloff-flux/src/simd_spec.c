#include <wasm_simd128.h>

void simd_hann_window(const float *pcm, const float *win, float *out_re, float *out_im, int n) {
    v128_t z = wasm_f32x4_splat(0.0f);
    for (int i = 0; i + 4 <= n; i += 4) {
        v128_t x = wasm_v128_load(&pcm[i]);
        v128_t w = wasm_v128_load(&win[i]);
        wasm_v128_store(&out_re[i], wasm_f32x4_mul(x, w));
        wasm_v128_store(&out_im[i], z);
    }
}

void simd_power_mag(const float *re, const float *im, float *power, float *mag, int n_bins_pad) {
    for (int k = 0; k + 4 <= n_bins_pad; k += 4) {
        v128_t vr = wasm_v128_load(&re[k]);
        v128_t vi = wasm_v128_load(&im[k]);
        v128_t p = wasm_f32x4_add(wasm_f32x4_mul(vr, vr), wasm_f32x4_mul(vi, vi));
        v128_t m = wasm_f32x4_sqrt(p);
        wasm_v128_store(&power[k], p);
        wasm_v128_store(&mag[k], m);
    }
}
