#include "llf.h"

static inline int clamp_i(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

FloatImage llf_alloc_image(int w, int h) {
    FloatImage img;
    img.width = w;
    img.height = h;
    img.data = (float *)glorp_calloc((size_t)w * (size_t)h, sizeof(float));
    return img;
}

/* 5-tap Burt-Adelson kernel: [1, 4, 6, 4, 1] / 16 */
void llf_downsample_2x(const FloatImage *src, FloatImage *dst, float *tmp) {
    const int sw = src->width;
    const int sh = src->height;
    const int dw = dst->width;
    const int dh = dst->height;

    const v128_t k0 = wasm_f32x4_splat(1.0f / 16.0f);
    const v128_t k1 = wasm_f32x4_splat(4.0f / 16.0f);
    const v128_t k2 = wasm_f32x4_splat(6.0f / 16.0f);

    /* Horizontal pass + 2x decimation into tmp[sh * dw] */
    for (int y = 0; y < sh; y++) {
        const float *srow = src->data + y * sw;
        float *trow = tmp + y * dw;
        for (int dx = 0; dx < dw; dx++) {
            int sx = dx * 2;
            float p_2 = srow[clamp_i(sx - 2, 0, sw - 1)];
            float p_1 = srow[clamp_i(sx - 1, 0, sw - 1)];
            float p0  = srow[clamp_i(sx,     0, sw - 1)];
            float p1  = srow[clamp_i(sx + 1, 0, sw - 1)];
            float p2  = srow[clamp_i(sx + 2, 0, sw - 1)];
            trow[dx] = (p_2 + p2) * (1.0f / 16.0f) + (p_1 + p1) * (4.0f / 16.0f) + p0 * (6.0f / 16.0f);
        }
    }

    /* Vertical pass + 2x decimation using relaxed-SIMD FMA across 4 columns */
    for (int dy = 0; dy < dh; dy++) {
        int sy = dy * 2;
        const float *r_2 = tmp + clamp_i(sy - 2, 0, sh - 1) * dw;
        const float *r_1 = tmp + clamp_i(sy - 1, 0, sh - 1) * dw;
        const float *r0  = tmp + clamp_i(sy,     0, sh - 1) * dw;
        const float *r1  = tmp + clamp_i(sy + 1, 0, sh - 1) * dw;
        const float *r2  = tmp + clamp_i(sy + 2, 0, sh - 1) * dw;
        float *drow = dst->data + dy * dw;

        int dx = 0;
        for (; dx + 4 <= dw; dx += 4) {
            v128_t v_2 = wasm_v128_load(r_2 + dx);
            v128_t v_1 = wasm_v128_load(r_1 + dx);
            v128_t v0  = wasm_v128_load(r0 + dx);
            v128_t v1  = wasm_v128_load(r1 + dx);
            v128_t v2  = wasm_v128_load(r2 + dx);

            v128_t sum = wasm_f32x4_mul(k2, v0);
            sum = wasm_f32x4_relaxed_madd(k1, wasm_f32x4_add(v_1, v1), sum);
            sum = wasm_f32x4_relaxed_madd(k0, wasm_f32x4_add(v_2, v2), sum);
            wasm_v128_store(drow + dx, sum);
        }
        for (; dx < dw; dx++) {
            drow[dx] = (r_2[dx] + r2[dx]) * (1.0f / 16.0f) +
                       (r_1[dx] + r1[dx]) * (4.0f / 16.0f) +
                       r0[dx] * (6.0f / 16.0f);
        }
    }
}

void llf_upsample_2x(const FloatImage *src, FloatImage *dst, float *tmp) {
    const int sw = src->width;
    const int sh = src->height;
    const int dw = dst->width;
    const int dh = dst->height;

    /* Horizontal 2x expand (weights sum to 1.0 per output phase) */
    for (int sy = 0; sy < sh; sy++) {
        const float *srow = src->data + sy * sw;
        float *trow = tmp + sy * dw;
        for (int dx = 0; dx < dw; dx++) {
            if ((dx & 1) == 0) {
                int sx = dx >> 1;
                float sm1 = srow[clamp_i(sx - 1, 0, sw - 1)];
                float s0  = srow[clamp_i(sx,     0, sw - 1)];
                float sp1 = srow[clamp_i(sx + 1, 0, sw - 1)];
                trow[dx] = 0.125f * sm1 + 0.75f * s0 + 0.125f * sp1;
            } else {
                int sx = dx >> 1;
                float s0  = srow[clamp_i(sx,     0, sw - 1)];
                float sp1 = srow[clamp_i(sx + 1, 0, sw - 1)];
                trow[dx] = 0.5f * (s0 + sp1);
            }
        }
    }

    const v128_t w125 = wasm_f32x4_splat(0.125f);
    const v128_t w750 = wasm_f32x4_splat(0.75f);
    const v128_t w500 = wasm_f32x4_splat(0.5f);

    /* Vertical 2x expand with relaxed-SIMD */
    for (int dy = 0; dy < dh; dy++) {
        float *drow = dst->data + dy * dw;
        if ((dy & 1) == 0) {
            int sy = dy >> 1;
            const float *rm1 = tmp + clamp_i(sy - 1, 0, sh - 1) * dw;
            const float *r0  = tmp + clamp_i(sy,     0, sh - 1) * dw;
            const float *rp1 = tmp + clamp_i(sy + 1, 0, sh - 1) * dw;
            int dx = 0;
            for (; dx + 4 <= dw; dx += 4) {
                v128_t vm1 = wasm_v128_load(rm1 + dx);
                v128_t v0  = wasm_v128_load(r0 + dx);
                v128_t vp1 = wasm_v128_load(rp1 + dx);
                v128_t acc = wasm_f32x4_mul(w750, v0);
                acc = wasm_f32x4_relaxed_madd(w125, wasm_f32x4_add(vm1, vp1), acc);
                wasm_v128_store(drow + dx, acc);
            }
            for (; dx < dw; dx++) {
                drow[dx] = 0.125f * rm1[dx] + 0.75f * r0[dx] + 0.125f * rp1[dx];
            }
        } else {
            int sy = dy >> 1;
            const float *r0  = tmp + clamp_i(sy,     0, sh - 1) * dw;
            const float *rp1 = tmp + clamp_i(sy + 1, 0, sh - 1) * dw;
            int dx = 0;
            for (; dx + 4 <= dw; dx += 4) {
                v128_t v0  = wasm_v128_load(r0 + dx);
                v128_t vp1 = wasm_v128_load(rp1 + dx);
                wasm_v128_store(drow + dx, wasm_f32x4_mul(w500, wasm_f32x4_add(v0, vp1)));
            }
            for (; dx < dw; dx++) {
                drow[dx] = 0.5f * (r0[dx] + rp1[dx]);
            }
        }
    }
}

void llf_build_gaussian(const FloatImage *src, Pyramid *pyr, int levels) {
    pyr->levels = levels;
    int w = src->width;
    int h = src->height;
    pyr->lvl[0] = llf_alloc_image(w, h);
    memcpy(pyr->lvl[0].data, src->data, (size_t)w * (size_t)h * sizeof(float));

    float *tmp = (float *)glorp_malloc((size_t)w * (size_t)h * sizeof(float));
    for (int l = 1; l < levels; l++) {
        int nw = (pyr->lvl[l - 1].width + 1) >> 1;
        int nh = (pyr->lvl[l - 1].height + 1) >> 1;
        pyr->lvl[l] = llf_alloc_image(nw, nh);
        llf_downsample_2x(&pyr->lvl[l - 1], &pyr->lvl[l], tmp);
    }
    glorp_free(tmp);
}

void llf_build_laplacian(const FloatImage *src, Pyramid *pyr, int levels) {
    Pyramid g;
    llf_build_gaussian(src, &g, levels);
    pyr->levels = levels;

    int w0 = src->width;
    int h0 = src->height;
    float *tmp = (float *)glorp_malloc((size_t)w0 * (size_t)h0 * sizeof(float));
    float *up  = (float *)glorp_malloc((size_t)w0 * (size_t)h0 * sizeof(float));

    for (int l = 0; l < levels - 1; l++) {
        int w = g.lvl[l].width;
        int h = g.lvl[l].height;
        pyr->lvl[l] = llf_alloc_image(w, h);

        FloatImage up_img = { w, h, up };
        llf_upsample_2x(&g.lvl[l + 1], &up_img, tmp);

        int n = w * h;
        int i = 0;
        for (; i + 4 <= n; i += 4) {
            v128_t vg = wasm_v128_load(g.lvl[l].data + i);
            v128_t vu = wasm_v128_load(up + i);
            wasm_v128_store(pyr->lvl[l].data + i, wasm_f32x4_sub(vg, vu));
        }
        for (; i < n; i++) {
            pyr->lvl[l].data[i] = g.lvl[l].data[i] - up[i];
        }
    }

    int wl = g.lvl[levels - 1].width;
    int hl = g.lvl[levels - 1].height;
    pyr->lvl[levels - 1] = llf_alloc_image(wl, hl);
    memcpy(pyr->lvl[levels - 1].data, g.lvl[levels - 1].data, (size_t)wl * (size_t)hl * sizeof(float));

    for (int l = 0; l < levels; l++) glorp_free(g.lvl[l].data);
    glorp_free(tmp);
    glorp_free(up);
}

void llf_collapse_laplacian(const Pyramid *lap, FloatImage *out) {
    int levels = lap->levels;
    int w0 = lap->lvl[0].width;
    int h0 = lap->lvl[0].height;

    float *tmp = (float *)glorp_malloc((size_t)w0 * (size_t)h0 * sizeof(float));
    float *cur = (float *)glorp_malloc((size_t)w0 * (size_t)h0 * sizeof(float));
    float *nxt = (float *)glorp_malloc((size_t)w0 * (size_t)h0 * sizeof(float));

    int lw = lap->lvl[levels - 1].width;
    int lh = lap->lvl[levels - 1].height;
    memcpy(cur, lap->lvl[levels - 1].data, (size_t)lw * (size_t)lh * sizeof(float));

    for (int l = levels - 2; l >= 0; l--) {
        int cw = lap->lvl[l + 1].width;
        int ch = lap->lvl[l + 1].height;
        int nw = lap->lvl[l].width;
        int nh = lap->lvl[l].height;

        FloatImage src_img = { cw, ch, cur };
        FloatImage up_img  = { nw, nh, nxt };
        llf_upsample_2x(&src_img, &up_img, tmp);

        int n = nw * nh;
        int i = 0;
        for (; i + 4 <= n; i += 4) {
            v128_t vu = wasm_v128_load(nxt + i);
            v128_t vl = wasm_v128_load(lap->lvl[l].data + i);
            wasm_v128_store(cur + i, wasm_f32x4_add(vu, vl));
        }
        for (; i < n; i++) {
            cur[i] = nxt[i] + lap->lvl[l].data[i];
        }
    }

    memcpy(out->data, cur, (size_t)w0 * (size_t)h0 * sizeof(float));
    glorp_free(tmp);
    glorp_free(cur);
    glorp_free(nxt);
}
