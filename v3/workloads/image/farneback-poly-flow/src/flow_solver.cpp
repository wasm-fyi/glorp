#include "farneback.hpp"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

static inline float sample_bilinear(const float *buf, int w, int h, float x, float y) {
    if (x < 0.0f) x = 0.0f;
    if (y < 0.0f) y = 0.0f;
    if (x > (float)(w - 1)) x = (float)(w - 1);
    if (y > (float)(h - 1)) y = (float)(h - 1);

    int x0 = (int)x;
    int y0 = (int)y;
    int x1 = (x0 + 1 < w) ? (x0 + 1) : x0;
    int y1 = (y0 + 1 < h) ? (y0 + 1) : y0;
    float fx = x - (float)x0;
    float fy = y - (float)y0;

    float v00 = buf[(size_t)y0 * (size_t)w + (size_t)x0];
    float v10 = buf[(size_t)y0 * (size_t)w + (size_t)x1];
    float v01 = buf[(size_t)y1 * (size_t)w + (size_t)x0];
    float v11 = buf[(size_t)y1 * (size_t)w + (size_t)x1];

    float top = v00 + fx * (v10 - v00);
    float bot = v01 + fx * (v11 - v01);
    return top + fy * (bot - top);
}

/* Separable box/triangle spatial integration for G and h fields */
static void box_blur_plane(const float *src, float *dst, float *tmp, int w, int h, int rad) {
    float inv_k = 1.0f / (float)(2 * rad + 1);
    for (int y = 0; y < h; y++) {
        const float *r = &src[(size_t)y * (size_t)w];
        float *o = &tmp[(size_t)y * (size_t)w];
        float sum = 0.0f;
        for (int k = -rad; k <= rad; k++) {
            int cx = (k < 0) ? 0 : ((k >= w) ? (w - 1) : k);
            sum += r[cx];
        }
        o[0] = sum * inv_k;
        for (int x = 1; x < w; x++) {
            int add_x = (x + rad < w) ? (x + rad) : (w - 1);
            int sub_x = (x - rad - 1 >= 0) ? (x - rad - 1) : 0;
            sum += r[add_x] - r[sub_x];
            o[x] = sum * inv_k;
        }
    }

    v128_t v_inv = wasm_f32x4_splat(inv_k);
    for (int x = 0; x + 4 <= w; x += 4) {
        v128_t sum = wasm_f32x4_splat(0.0f);
        for (int k = -rad; k <= rad; k++) {
            int cy = (k < 0) ? 0 : ((k >= h) ? (h - 1) : k);
            sum = wasm_f32x4_add(sum, wasm_v128_load(&tmp[(size_t)cy * (size_t)w + (size_t)x]));
        }
        wasm_v128_store(&dst[x], wasm_f32x4_mul(sum, v_inv));
        for (int y = 1; y < h; y++) {
            int add_y = (y + rad < h) ? (y + rad) : (h - 1);
            int sub_y = (y - rad - 1 >= 0) ? (y - rad - 1) : 0;
            v128_t va = wasm_v128_load(&tmp[(size_t)add_y * (size_t)w + (size_t)x]);
            v128_t vs = wasm_v128_load(&tmp[(size_t)sub_y * (size_t)w + (size_t)x]);
            sum = wasm_f32x4_add(sum, wasm_f32x4_sub(va, vs));
            wasm_v128_store(&dst[(size_t)y * (size_t)w + (size_t)x], wasm_f32x4_mul(sum, v_inv));
        }
    }
    for (int x = (w & ~3); x < w; x++) {
        float sum = 0.0f;
        for (int k = -rad; k <= rad; k++) {
            int cy = (k < 0) ? 0 : ((k >= h) ? (h - 1) : k);
            sum += tmp[(size_t)cy * (size_t)w + (size_t)x];
        }
        dst[x] = sum * inv_k;
        for (int y = 1; y < h; y++) {
            int add_y = (y + rad < h) ? (y + rad) : (h - 1);
            int sub_y = (y - rad - 1 >= 0) ? (y - rad - 1) : 0;
            sum += tmp[(size_t)add_y * (size_t)w + (size_t)x] - tmp[(size_t)sub_y * (size_t)w + (size_t)x];
            dst[(size_t)y * (size_t)w + (size_t)x] = sum * inv_k;
        }
    }
}

static void upsample_flow(const FlowField &coarse, FlowField &fine) {
    for (int y = 0; y < fine.h; y++) {
        float cy = ((float)y + 0.5f) * 0.5f - 0.5f;
        for (int x = 0; x < fine.w; x++) {
            float cx = ((float)x + 0.5f) * 0.5f - 0.5f;
            size_t idx = (size_t)y * (size_t)fine.w + (size_t)x;
            fine.u[idx] = 2.0f * sample_bilinear(coarse.u, coarse.w, coarse.h, cx, cy);
            fine.v[idx] = 2.0f * sample_bilinear(coarse.v, coarse.w, coarse.h, cx, cy);
        }
    }
}

void solve_farneback_pyramid(const Pyramid5 &p1, const Pyramid5 &p2, FlowField &out_flow) {
    FlowField prev = {0, 0, nullptr, nullptr};

    for (int level = Pyramid5::LEVELS - 1; level >= 0; level--) {
        int w = p1.lvl[level].w;
        int h = p1.lvl[level].h;
        size_t n = (size_t)w * (size_t)h;

        FlowField cur = alloc_flow(w, h);
        if (prev.u != nullptr) {
            upsample_flow(prev, cur);
            free(prev.u);
            free(prev.v);
        }

        PolyField pf1 = alloc_poly(w, h);
        PolyField pf2 = alloc_poly(w, h);
        poly_expand_2d(p1.lvl[level], pf1, 5, 1.1f);
        poly_expand_2d(p2.lvl[level], pf2, 5, 1.1f);

        float *g00 = (float *)malloc(n * sizeof(float));
        float *g01 = (float *)malloc(n * sizeof(float));
        float *g11 = (float *)malloc(n * sizeof(float));
        float *h0  = (float *)malloc(n * sizeof(float));
        float *h1  = (float *)malloc(n * sizeof(float));

        float *sg00 = (float *)malloc(n * sizeof(float));
        float *sg01 = (float *)malloc(n * sizeof(float));
        float *sg11 = (float *)malloc(n * sizeof(float));
        float *sh0  = (float *)malloc(n * sizeof(float));
        float *sh1  = (float *)malloc(n * sizeof(float));
        float *tmp  = (float *)malloc(n * sizeof(float));

        int n_iters = (level >= 2) ? 4 : 3;
        int win_rad = (level >= 2) ? 4 : 5;

        for (int iter = 0; iter < n_iters; iter++) {
            for (int y = 0; y < h; y++) {
                for (int x = 0; x < w; x++) {
                    size_t idx = (size_t)y * (size_t)w + (size_t)x;
                    float dx = cur.u[idx];
                    float dy = cur.v[idx];
                    float wx = (float)x + dx;
                    float wy = (float)y + dy;

                    float a1_xx = pf1.axx[idx], a1_yy = pf1.ayy[idx], a1_xy = 0.5f * pf1.axy[idx];
                    float a2_xx = sample_bilinear(pf2.axx, w, h, wx, wy);
                    float a2_yy = sample_bilinear(pf2.ayy, w, h, wx, wy);
                    float a2_xy = 0.5f * sample_bilinear(pf2.axy, w, h, wx, wy);

                    float b1_x = pf1.bx[idx], b1_y = pf1.by[idx];
                    float b2_x = sample_bilinear(pf2.bx, w, h, wx, wy);
                    float b2_y = sample_bilinear(pf2.by, w, h, wx, wy);

                    float a_xx = 0.5f * (a1_xx + a2_xx);
                    float a_yy = 0.5f * (a1_yy + a2_yy);
                    float a_xy = 0.5f * (a1_xy + a2_xy);

                    float db_x = -0.5f * (b2_x - b1_x) + (a_xx * dx + a_xy * dy);
                    float db_y = -0.5f * (b2_y - b1_y) + (a_xy * dx + a_yy * dy);

                    /* Scale down quadratic boundary weight slightly */
                    float c_scale = (wx >= 1.0f && wx <= (float)(w - 2) && wy >= 1.0f && wy <= (float)(h - 2)) ? 1.0f : 0.2f;
                    g00[idx] = c_scale * (a_xx * a_xx + a_xy * a_xy);
                    g01[idx] = c_scale * (a_xx * a_xy + a_xy * a_yy);
                    g11[idx] = c_scale * (a_xy * a_xy + a_yy * a_yy);
                    h0[idx]  = c_scale * (a_xx * db_x + a_xy * db_y);
                    h1[idx]  = c_scale * (a_xy * db_x + a_yy * db_y);
                }
            }

            /* Two-pass box integration approximates Gaussian spatial window */
            box_blur_plane(g00, sg00, tmp, w, h, win_rad);
            box_blur_plane(g01, sg01, tmp, w, h, win_rad);
            box_blur_plane(g11, sg11, tmp, w, h, win_rad);
            box_blur_plane(h0,  sh0,  tmp, w, h, win_rad);
            box_blur_plane(h1,  sh1,  tmp, w, h, win_rad);

            /* Solve 2x2 system G * d = h via relaxed-SIMD */
            v128_t v_reg = wasm_f32x4_splat(1e-2f);
            v128_t v_min_det = wasm_f32x4_splat(1e-5f);
            v128_t v_max_step = wasm_f32x4_splat(8.0f);
            v128_t v_min_step = wasm_f32x4_splat(-8.0f);

            size_t i = 0;
            for (; i + 4 <= n; i += 4) {
                v128_t a = wasm_f32x4_add(wasm_v128_load(&sg00[i]), v_reg);
                v128_t b = wasm_v128_load(&sg01[i]);
                v128_t c = wasm_f32x4_add(wasm_v128_load(&sg11[i]), v_reg);
                v128_t rhs0 = wasm_v128_load(&sh0[i]);
                v128_t rhs1 = wasm_v128_load(&sh1[i]);

                v128_t det = wasm_f32x4_relaxed_nmadd(b, b, wasm_f32x4_mul(a, c));
                v128_t safe_det = wasm_f32x4_relaxed_max(det, v_min_det);
                v128_t inv_det = wasm_f32x4_div(wasm_f32x4_splat(1.0f), safe_det);

                v128_t du = wasm_f32x4_mul(wasm_f32x4_relaxed_nmadd(b, rhs1, wasm_f32x4_mul(c, rhs0)), inv_det);
                v128_t dv = wasm_f32x4_mul(wasm_f32x4_relaxed_nmadd(b, rhs0, wasm_f32x4_mul(a, rhs1)), inv_det);

                du = wasm_f32x4_relaxed_max(wasm_f32x4_relaxed_min(du, v_max_step), v_min_step);
                dv = wasm_f32x4_relaxed_max(wasm_f32x4_relaxed_min(dv, v_max_step), v_min_step);

                wasm_v128_store(&cur.u[i], du);
                wasm_v128_store(&cur.v[i], dv);
            }
            for (; i < n; i++) {
                float a = sg00[i] + 1e-2f;
                float b = sg01[i];
                float c = sg11[i] + 1e-2f;
                float det = a * c - b * b;
                if (det < 1e-5f) det = 1e-5f;
                float inv_det = 1.0f / det;
                float du = (c * sh0[i] - b * sh1[i]) * inv_det;
                float dv = (a * sh1[i] - b * sh0[i]) * inv_det;
                if (du > 8.0f) du = 8.0f; else if (du < -8.0f) du = -8.0f;
                if (dv > 8.0f) dv = 8.0f; else if (dv < -8.0f) dv = -8.0f;
                cur.u[i] = du;
                cur.v[i] = dv;
            }
        }

        free(g00); free(g01); free(g11); free(h0); free(h1);
        free(sg00); free(sg01); free(sg11); free(sh0); free(sh1); free(tmp);
        free(pf1.c); free(pf1.bx); free(pf1.by); free(pf1.axx); free(pf1.ayy); free(pf1.axy);
        free(pf2.c); free(pf2.bx); free(pf2.by); free(pf2.axx); free(pf2.ayy); free(pf2.axy);

        prev = cur;
    }

    memcpy(out_flow.u, prev.u, (size_t)out_flow.w * (size_t)out_flow.h * sizeof(float));
    memcpy(out_flow.v, prev.v, (size_t)out_flow.w * (size_t)out_flow.h * sizeof(float));
    free(prev.u);
    free(prev.v);
}
