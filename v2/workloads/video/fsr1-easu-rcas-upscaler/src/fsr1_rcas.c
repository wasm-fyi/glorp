#include "fsr1.h"

/*
 * FSR1 Robust Contrast-Adaptive Sharpening (RCAS):
 * 5-tap cross filter (N, W, M, E, S) that limits negative lobe amplitude
 * so no channel rings outside [0, 1] or amplifies existing noise peaks.
 */
#define FSR_RCAS_LIMIT 0.1875f /* -(1/4 - 1/16) peak-limited negative lobe */

static inline v128_t rcas_load(const FsrFrame *src, int32_t x, int32_t y) {
    int32_t cx = fsr1_clampi(x, 0, src->width - 1);
    int32_t cy = fsr1_clampi(y, 0, src->height - 1);
    return wasm_v128_load(&src->rgba[(size_t)(cy * src->width + cx) * 4u]);
}

void fsr1_rcas_sharpen(const FsrFrame *src, FsrFrame *dst, float sharpness) {
    const int32_t w = src->width;
    const int32_t h = src->height;
    const v128_t vzero = wasm_f32x4_splat(0.0f);
    const v128_t vone = wasm_f32x4_splat(1.0f);
    const v128_t vneg4 = wasm_f32x4_splat(-4.0f);
    const v128_t veps = wasm_f32x4_splat(1e-6f);

    for (int32_t y = 0; y < h; y++) {
        for (int32_t x = 0; x < w; x++) {
            v128_t n = rcas_load(src, x, y - 1);
            v128_t wt = rcas_load(src, x - 1, y);
            v128_t m = rcas_load(src, x, y);
            v128_t e = rcas_load(src, x + 1, y);
            v128_t s = rcas_load(src, x, y + 1);

            /* Per-channel min/max of 4 neighbors and center */
            v128_t min4 = wasm_f32x4_min(wasm_f32x4_min(n, wt), wasm_f32x4_min(e, s));
            v128_t max4 = wasm_f32x4_max(wasm_f32x4_max(n, wt), wasm_f32x4_max(e, s));
            v128_t mn = wasm_f32x4_min(min4, m);
            v128_t mx = wasm_f32x4_max(max4, m);

            /* Peak-preserving negative lobe limit per channel */
            v128_t hitMin = wasm_f32x4_div(mn, wasm_f32x4_sub(wasm_f32x4_mul(wasm_f32x4_splat(4.0f), max4), vzero));
            /* Exact FSR1 RCAS lobe limit: min(min4/(4*max4), (1-max4)/(4*min4 - 4)) */
            v128_t denomMin = wasm_f32x4_add(wasm_f32x4_mul(wasm_f32x4_splat(4.0f), max4), veps);
            v128_t denomMax = wasm_f32x4_sub(wasm_f32x4_mul(wasm_f32x4_splat(4.0f), min4), wasm_f32x4_splat(4.0f));
            denomMax = wasm_f32x4_min(denomMax, wasm_f32x4_splat(-1e-6f));
            hitMin = wasm_f32x4_div(min4, denomMin);
            v128_t hitMax = wasm_f32x4_div(wasm_f32x4_sub(vone, max4), denomMax);

            v128_t lobe_vec = wasm_f32x4_max(
                wasm_f32x4_splat(-FSR_RCAS_LIMIT),
                wasm_f32x4_min(wasm_f32x4_max(hitMin, hitMax), vzero)
            );

            /* Conservative scalar lobe across R, G, B weighted by user sharpness */
            float lr = wasm_f32x4_extract_lane(lobe_vec, 0);
            float lg = wasm_f32x4_extract_lane(lobe_vec, 1);
            float lb = wasm_f32x4_extract_lane(lobe_vec, 2);
            float lobe = lr;
            if (lg > lobe) lobe = lg;
            if (lb > lobe) lobe = lb;
            lobe *= sharpness;
            if (lobe < -FSR_RCAS_LIMIT) lobe = -FSR_RCAS_LIMIT;
            if (lobe > 0.0f) lobe = 0.0f;

            v128_t vlobe = wasm_f32x4_splat(lobe);
            v128_t rcp = wasm_f32x4_splat(1.0f / (4.0f * lobe + 1.0f));
            v128_t sum4 = wasm_f32x4_add(wasm_f32x4_add(n, wt), wasm_f32x4_add(e, s));
            v128_t out = wasm_f32x4_mul(wasm_f32x4_add(wasm_f32x4_mul(sum4, vlobe), m), rcp);
            out = wasm_f32x4_min(wasm_f32x4_max(out, mn), mx);
            out = wasm_f32x4_min(wasm_f32x4_max(out, vzero), vone);
            (void)vneg4;

            wasm_v128_store(&dst->rgba[(size_t)(y * w + x) * 4u], out);
        }
    }
}

void fsr1_quantize_rgba8(const FsrFrame *src, uint8_t *dst_rgba8) {
    const size_t total_pixels = (size_t)src->width * (size_t)src->height;
    const v128_t scale = wasm_f32x4_splat(255.0f);
    const v128_t half = wasm_f32x4_splat(0.5f);
    const v128_t vzero = wasm_f32x4_splat(0.0f);
    const v128_t v255 = wasm_f32x4_splat(255.0f);

    for (size_t i = 0; i < total_pixels; i++) {
        v128_t px = wasm_v128_load(&src->rgba[i * 4u]);
        px = wasm_f32x4_add(wasm_f32x4_mul(px, scale), half);
        px = wasm_f32x4_min(wasm_f32x4_max(px, vzero), v255);
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(px);
        dst_rgba8[i * 4u + 0] = (uint8_t)wasm_i32x4_extract_lane(qi, 0);
        dst_rgba8[i * 4u + 1] = (uint8_t)wasm_i32x4_extract_lane(qi, 1);
        dst_rgba8[i * 4u + 2] = (uint8_t)wasm_i32x4_extract_lane(qi, 2);
        dst_rgba8[i * 4u + 3] = 255u;
    }
}
