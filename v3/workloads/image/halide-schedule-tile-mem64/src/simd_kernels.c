#include <wasm_simd128.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Relaxed-SIMD horizontal 5-tap separable Gaussian blur & unsharp-mask kernels
 * operating over Halide tile strips in memory64 linear memory.
 */

void halide_blur5_row_simd(const float *src, float *dst, int width) {
    const float w0 = 0.06136f;
    const float w1 = 0.24477f;
    const float w2 = 0.38774f;

    v128_t vw0 = wasm_f32x4_splat(w0);
    v128_t vw1 = wasm_f32x4_splat(w1);
    v128_t vw2 = wasm_f32x4_splat(w2);

    int x = 2;
    for (; x + 4 <= width - 2; x += 4) {
        v128_t m2 = wasm_v128_load(&src[x - 2]);
        v128_t m1 = wasm_v128_load(&src[x - 1]);
        v128_t c0 = wasm_v128_load(&src[x]);
        v128_t p1 = wasm_v128_load(&src[x + 1]);
        v128_t p2 = wasm_v128_load(&src[x + 2]);

        v128_t acc = wasm_f32x4_mul(c0, vw2);
        acc = wasm_f32x4_relaxed_madd(wasm_f32x4_add(m1, p1), vw1, acc);
        acc = wasm_f32x4_relaxed_madd(wasm_f32x4_add(m2, p2), vw0, acc);
        wasm_v128_store(&dst[x], acc);
    }
    for (; x < width - 2; x++) {
        dst[x] = w0 * (src[x - 2] + src[x + 2]) + w1 * (src[x - 1] + src[x + 1]) + w2 * src[x];
    }
}

void halide_blur5_vert_sharpen_simd(
    const float *r_m2, const float *r_m1, const float *r_0,
    const float *r_p1, const float *r_p2,
    const float *orig_row, float *sharp_out, int width, float gain
) {
    v128_t vw0 = wasm_f32x4_splat(0.06136f);
    v128_t vw1 = wasm_f32x4_splat(0.24477f);
    v128_t vw2 = wasm_f32x4_splat(0.38774f);
    v128_t vgain = wasm_f32x4_splat(gain);
    v128_t vmin = wasm_f32x4_splat(0.0f);
    v128_t vmax = wasm_f32x4_splat(2.5f);

    int x = 0;
    for (; x + 4 <= width; x += 4) {
        v128_t m2 = wasm_v128_load(&r_m2[x]);
        v128_t m1 = wasm_v128_load(&r_m1[x]);
        v128_t c0 = wasm_v128_load(&r_0[x]);
        v128_t p1 = wasm_v128_load(&r_p1[x]);
        v128_t p2 = wasm_v128_load(&r_p2[x]);
        v128_t orig = wasm_v128_load(&orig_row[x]);

        v128_t blur = wasm_f32x4_mul(c0, vw2);
        blur = wasm_f32x4_relaxed_madd(wasm_f32x4_add(m1, p1), vw1, blur);
        blur = wasm_f32x4_relaxed_madd(wasm_f32x4_add(m2, p2), vw0, blur);

        /* Unsharp mask: orig + gain * (orig - blur) */
        v128_t diff = wasm_f32x4_sub(orig, blur);
        v128_t sharp = wasm_f32x4_relaxed_madd(diff, vgain, orig);
        sharp = wasm_f32x4_relaxed_max(wasm_f32x4_relaxed_min(sharp, vmax), vmin);
        wasm_v128_store(&sharp_out[x], sharp);
    }
    for (; x < width; x++) {
        float blur = 0.06136f * (r_m2[x] + r_p2[x]) + 0.24477f * (r_m1[x] + r_p1[x]) + 0.38774f * r_0[x];
        float sharp = orig_row[x] + gain * (orig_row[x] - blur);
        if (sharp < 0.0f) sharp = 0.0f;
        if (sharp > 2.5f) sharp = 2.5f;
        sharp_out[x] = sharp;
    }
}
