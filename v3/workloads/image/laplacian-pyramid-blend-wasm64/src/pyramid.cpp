#include "pyramid.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

namespace lp {

static inline int clamp_idx(int i, int n) {
    if (i < 0) return 0;
    if (i >= n) return n - 1;
    return i;
}

void alloc_pyramid(Pyramid &p) {
    int w = BASE_W;
    int h = BASE_H;
    for (int k = 0; k < LEVELS; k++) {
        p.lvl[k].width = w;
        p.lvl[k].height = h;
        p.lvl[k].data = static_cast<Pixel4f *>(glorp_malloc(static_cast<size_t>(w * h) * sizeof(Pixel4f)));
        w >>= 1;
        h >>= 1;
    }
}

// Separable Burt-Adelson 5-tap Gaussian downsample (weights: 1/16, 4/16, 6/16, 4/16, 1/16)
static void reduce_5x5_simd(const PyramidLevel &src, PyramidLevel &dst, Pixel4f *scratch) {
    const int sw = src.width;
    const int sh = src.height;
    const int dw = dst.width;
    const int dh = dst.height;

    const v128_t w0 = wasm_f32x4_splat(0.0625f);
    const v128_t w1 = wasm_f32x4_splat(0.25f);
    const v128_t w2 = wasm_f32x4_splat(0.375f);

    // Horizontal pass into scratch (dw x sh)
    for (int y = 0; y < sh; y++) {
        const Pixel4f *row = src.data + y * sw;
        Pixel4f *out = scratch + y * dw;
        for (int x = 0; x < dw; x++) {
            int cx = x * 2;
            v128_t p_m2 = wasm_v128_load(&row[clamp_idx(cx - 2, sw)]);
            v128_t p_m1 = wasm_v128_load(&row[clamp_idx(cx - 1, sw)]);
            v128_t p_0  = wasm_v128_load(&row[cx]);
            v128_t p_p1 = wasm_v128_load(&row[clamp_idx(cx + 1, sw)]);
            v128_t p_p2 = wasm_v128_load(&row[clamp_idx(cx + 2, sw)]);

            v128_t s0 = wasm_f32x4_mul(wasm_f32x4_add(p_m2, p_p2), w0);
            v128_t s1 = wasm_f32x4_mul(wasm_f32x4_add(p_m1, p_p1), w1);
            v128_t s2 = wasm_f32x4_mul(p_0, w2);
            wasm_v128_store(&out[x], wasm_f32x4_add(s2, wasm_f32x4_add(s0, s1)));
        }
    }

    // Vertical pass from scratch (dw x sh) -> dst (dw x dh)
    for (int y = 0; y < dh; y++) {
        int cy = y * 2;
        const Pixel4f *r_m2 = scratch + clamp_idx(cy - 2, sh) * dw;
        const Pixel4f *r_m1 = scratch + clamp_idx(cy - 1, sh) * dw;
        const Pixel4f *r_0  = scratch + cy * dw;
        const Pixel4f *r_p1 = scratch + clamp_idx(cy + 1, sh) * dw;
        const Pixel4f *r_p2 = scratch + clamp_idx(cy + 2, sh) * dw;
        Pixel4f *out = dst.data + y * dw;
        for (int x = 0; x < dw; x++) {
            v128_t p_m2 = wasm_v128_load(&r_m2[x]);
            v128_t p_m1 = wasm_v128_load(&r_m1[x]);
            v128_t p_0  = wasm_v128_load(&r_0[x]);
            v128_t p_p1 = wasm_v128_load(&r_p1[x]);
            v128_t p_p2 = wasm_v128_load(&r_p2[x]);

            v128_t s0 = wasm_f32x4_mul(wasm_f32x4_add(p_m2, p_p2), w0);
            v128_t s1 = wasm_f32x4_mul(wasm_f32x4_add(p_m1, p_p1), w1);
            v128_t s2 = wasm_f32x4_mul(p_0, w2);
            wasm_v128_store(&out[x], wasm_f32x4_add(s2, wasm_f32x4_add(s0, s1)));
        }
    }
}

// Separable Burt-Adelson 2x expand using polyphase 5-tap weights (sum=1 per phase)
static void expand_5x5_simd(const PyramidLevel &src, int dw, int dh, Pixel4f *dst, Pixel4f *scratch) {
    const int sw = src.width;
    const int sh = src.height;

    const v128_t we_edge = wasm_f32x4_splat(0.125f);
    const v128_t we_mid  = wasm_f32x4_splat(0.75f);
    const v128_t wo_half = wasm_f32x4_splat(0.5f);

    // Horizontal expand: sw x sh -> dw x sh in scratch
    for (int y = 0; y < sh; y++) {
        const Pixel4f *row = src.data + y * sw;
        Pixel4f *out = scratch + y * dw;
        for (int sx = 0; sx < sw; sx++) {
            v128_t pm1 = wasm_v128_load(&row[clamp_idx(sx - 1, sw)]);
            v128_t p0  = wasm_v128_load(&row[sx]);
            v128_t pp1 = wasm_v128_load(&row[clamp_idx(sx + 1, sw)]);

            v128_t even = wasm_f32x4_add(
                wasm_f32x4_mul(p0, we_mid),
                wasm_f32x4_mul(wasm_f32x4_add(pm1, pp1), we_edge));
            v128_t odd = wasm_f32x4_mul(wasm_f32x4_add(p0, pp1), wo_half);

            wasm_v128_store(&out[sx * 2], even);
            wasm_v128_store(&out[sx * 2 + 1], odd);
        }
    }

    // Vertical expand: dw x sh -> dw x dh in dst
    for (int sy = 0; sy < sh; sy++) {
        const Pixel4f *rm1 = scratch + clamp_idx(sy - 1, sh) * dw;
        const Pixel4f *r0  = scratch + sy * dw;
        const Pixel4f *rp1 = scratch + clamp_idx(sy + 1, sh) * dw;
        Pixel4f *out_e = dst + (sy * 2) * dw;
        Pixel4f *out_o = dst + (sy * 2 + 1) * dw;
        for (int x = 0; x < dw; x++) {
            v128_t pm1 = wasm_v128_load(&rm1[x]);
            v128_t p0  = wasm_v128_load(&r0[x]);
            v128_t pp1 = wasm_v128_load(&rp1[x]);

            v128_t even = wasm_f32x4_add(
                wasm_f32x4_mul(p0, we_mid),
                wasm_f32x4_mul(wasm_f32x4_add(pm1, pp1), we_edge));
            v128_t odd = wasm_f32x4_mul(wasm_f32x4_add(p0, pp1), wo_half);

            wasm_v128_store(&out_e[x], even);
            wasm_v128_store(&out_o[x], odd);
        }
    }
}

void build_gaussian_pyramid(const Pixel4f *src, Pyramid &gp, Pixel4f *scratch) {
    const int n0 = gp.lvl[0].width * gp.lvl[0].height;
    for (int i = 0; i < n0; i++) {
        wasm_v128_store(&gp.lvl[0].data[i], wasm_v128_load(&src[i]));
    }
    for (int k = 0; k < LEVELS - 1; k++) {
        reduce_5x5_simd(gp.lvl[k], gp.lvl[k + 1], scratch);
    }
}

void build_laplacian_pyramid(const Pyramid &gp, Pyramid &lp_out, Pixel4f *scratch) {
    Pixel4f *expanded = scratch + BASE_W * BASE_H;
    for (int k = 0; k < LEVELS - 1; k++) {
        int w = gp.lvl[k].width;
        int h = gp.lvl[k].height;
        expand_5x5_simd(gp.lvl[k + 1], w, h, expanded, scratch);
        int n = w * h;
        for (int i = 0; i < n; i++) {
            v128_t g = wasm_v128_load(&gp.lvl[k].data[i]);
            v128_t e = wasm_v128_load(&expanded[i]);
            wasm_v128_store(&lp_out.lvl[k].data[i], wasm_f32x4_sub(g, e));
        }
    }
    int n_top = gp.lvl[LEVELS - 1].width * gp.lvl[LEVELS - 1].height;
    for (int i = 0; i < n_top; i++) {
        wasm_v128_store(&lp_out.lvl[LEVELS - 1].data[i], wasm_v128_load(&gp.lvl[LEVELS - 1].data[i]));
    }
}

void blend_laplacian_pyramids(
    const Pyramid &la,
    const Pyramid &lb,
    const Pyramid &mask_gp,
    Pyramid &out_lp
) {
    const v128_t ones = wasm_f32x4_splat(1.0f);
    for (int k = 0; k < LEVELS; k++) {
        int n = la.lvl[k].width * la.lvl[k].height;
        for (int i = 0; i < n; i++) {
            v128_t a = wasm_v128_load(&la.lvl[k].data[i]);
            v128_t b = wasm_v128_load(&lb.lvl[k].data[i]);
            v128_t m = wasm_v128_load(&mask_gp.lvl[k].data[i]);
            v128_t inv_m = wasm_f32x4_sub(ones, m);
            v128_t blended = wasm_f32x4_add(wasm_f32x4_mul(m, a), wasm_f32x4_mul(inv_m, b));
            wasm_v128_store(&out_lp.lvl[k].data[i], blended);
        }
    }
}

void collapse_laplacian_pyramid(const Pyramid &lp_in, Pixel4f *out_img, Pixel4f *scratch) {
    Pixel4f *cur = scratch + BASE_W * BASE_H;
    Pixel4f *next = scratch + 2 * BASE_W * BASE_H;

    int top_n = lp_in.lvl[LEVELS - 1].width * lp_in.lvl[LEVELS - 1].height;
    for (int i = 0; i < top_n; i++) {
        wasm_v128_store(&cur[i], wasm_v128_load(&lp_in.lvl[LEVELS - 1].data[i]));
    }

    for (int k = LEVELS - 2; k >= 0; k--) {
        PyramidLevel tmp_lvl{ lp_in.lvl[k + 1].width, lp_in.lvl[k + 1].height, cur };
        int w = lp_in.lvl[k].width;
        int h = lp_in.lvl[k].height;
        expand_5x5_simd(tmp_lvl, w, h, next, scratch);
        int n = w * h;
        for (int i = 0; i < n; i++) {
            v128_t l_val = wasm_v128_load(&lp_in.lvl[k].data[i]);
            v128_t e_val = wasm_v128_load(&next[i]);
            wasm_v128_store(&cur[i], wasm_f32x4_add(l_val, e_val));
        }
    }

    const int n0 = BASE_W * BASE_H;
    for (int i = 0; i < n0; i++) {
        wasm_v128_store(&out_img[i], wasm_v128_load(&cur[i]));
    }
}

} // namespace lp
