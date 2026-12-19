#include "farneback.hpp"
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

ImageF32 alloc_image(int w, int h) {
    ImageF32 img;
    img.w = w;
    img.h = h;
    img.data = (float *)calloc((size_t)w * (size_t)h, sizeof(float));
    return img;
}

PolyField alloc_poly(int w, int h) {
    size_t n = (size_t)w * (size_t)h;
    PolyField pf;
    pf.w = w;
    pf.h = h;
    pf.c   = (float *)calloc(n, sizeof(float));
    pf.bx  = (float *)calloc(n, sizeof(float));
    pf.by  = (float *)calloc(n, sizeof(float));
    pf.axx = (float *)calloc(n, sizeof(float));
    pf.ayy = (float *)calloc(n, sizeof(float));
    pf.axy = (float *)calloc(n, sizeof(float));
    return pf;
}

FlowField alloc_flow(int w, int h) {
    size_t n = (size_t)w * (size_t)h;
    FlowField ff;
    ff.w = w;
    ff.h = h;
    ff.u = (float *)calloc(n, sizeof(float));
    ff.v = (float *)calloc(n, sizeof(float));
    return ff;
}

static inline int clamp_idx(int v, int lo, int hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static ImageF32 gaussian_pyr_down(const ImageF32 &src) {
    int dw = (src.w + 1) / 2;
    int dh = (src.h + 1) / 2;
    ImageF32 tmp = alloc_image(src.w, src.h);
    ImageF32 dst = alloc_image(dw, dh);

    /* 5-tap separable binomial kernel [1, 4, 6, 4, 1] / 16 */
    const float k0 = 1.0f / 16.0f;
    const float k1 = 4.0f / 16.0f;
    const float k2 = 6.0f / 16.0f;

    v128_t vk0 = wasm_f32x4_splat(k0);
    v128_t vk1 = wasm_f32x4_splat(k1);
    v128_t vk2 = wasm_f32x4_splat(k2);

    /* Horizontal pass */
    for (int y = 0; y < src.h; y++) {
        const float *row = &src.data[(size_t)y * (size_t)src.w];
        float *out = &tmp.data[(size_t)y * (size_t)src.w];
        int x = 0;
        for (; x < 2 && x < src.w; x++) {
            out[x] = k0 * row[clamp_idx(x - 2, 0, src.w - 1)]
                   + k1 * row[clamp_idx(x - 1, 0, src.w - 1)]
                   + k2 * row[x]
                   + k1 * row[clamp_idx(x + 1, 0, src.w - 1)]
                   + k0 * row[clamp_idx(x + 2, 0, src.w - 1)];
        }
        for (; x + 4 <= src.w - 2; x += 4) {
            v128_t m2 = wasm_v128_load(&row[x - 2]);
            v128_t m1 = wasm_v128_load(&row[x - 1]);
            v128_t p0 = wasm_v128_load(&row[x]);
            v128_t p1 = wasm_v128_load(&row[x + 1]);
            v128_t p2 = wasm_v128_load(&row[x + 2]);
            v128_t acc = wasm_f32x4_mul(p0, vk2);
            acc = wasm_f32x4_relaxed_madd(wasm_f32x4_add(m1, p1), vk1, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_f32x4_add(m2, p2), vk0, acc);
            wasm_v128_store(&out[x], acc);
        }
        for (; x < src.w; x++) {
            out[x] = k0 * row[clamp_idx(x - 2, 0, src.w - 1)]
                   + k1 * row[clamp_idx(x - 1, 0, src.w - 1)]
                   + k2 * row[x]
                   + k1 * row[clamp_idx(x + 1, 0, src.w - 1)]
                   + k0 * row[clamp_idx(x + 2, 0, src.w - 1)];
        }
    }

    /* Vertical pass + 2x decimation */
    for (int dy = 0; dy < dh; dy++) {
        int sy = dy * 2;
        const float *r_m2 = &tmp.data[(size_t)clamp_idx(sy - 2, 0, src.h - 1) * (size_t)src.w];
        const float *r_m1 = &tmp.data[(size_t)clamp_idx(sy - 1, 0, src.h - 1) * (size_t)src.w];
        const float *r_0  = &tmp.data[(size_t)sy * (size_t)src.w];
        const float *r_p1 = &tmp.data[(size_t)clamp_idx(sy + 1, 0, src.h - 1) * (size_t)src.w];
        const float *r_p2 = &tmp.data[(size_t)clamp_idx(sy + 2, 0, src.h - 1) * (size_t)src.w];
        float *drow = &dst.data[(size_t)dy * (size_t)dw];
        for (int dx = 0; dx < dw; dx++) {
            int sx = dx * 2;
            drow[dx] = k0 * (r_m2[sx] + r_p2[sx]) + k1 * (r_m1[sx] + r_p1[sx]) + k2 * r_0[sx];
        }
    }

    free(tmp.data);
    return dst;
}

Pyramid5 build_pyramid5(const ImageF32 &src) {
    Pyramid5 pyr;
    pyr.lvl[0] = alloc_image(src.w, src.h);
    memcpy(pyr.lvl[0].data, src.data, (size_t)src.w * (size_t)src.h * sizeof(float));
    for (int i = 1; i < Pyramid5::LEVELS; i++) {
        pyr.lvl[i] = gaussian_pyr_down(pyr.lvl[i - 1]);
    }
    return pyr;
}
