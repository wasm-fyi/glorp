#include "klt.hpp"

namespace klt {

static inline int clamp_i(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static void downsample_2x_relaxed(const ImageF& src, ImageF& dst, float* tmp) {
    const int sw = src.w;
    const int sh = src.h;
    const int dw = dst.w;
    const int dh = dst.h;

    for (int y = 0; y < sh; ++y) {
        const float* sr = src.data + y * sw;
        float* tr = tmp + y * dw;
        for (int dx = 0; dx < dw; ++dx) {
            int sx = dx * 2;
            float v = (sr[clamp_i(sx - 2, 0, sw - 1)] + sr[clamp_i(sx + 2, 0, sw - 1)]) * (1.0f / 16.0f) +
                      (sr[clamp_i(sx - 1, 0, sw - 1)] + sr[clamp_i(sx + 1, 0, sw - 1)]) * (4.0f / 16.0f) +
                      sr[clamp_i(sx, 0, sw - 1)] * (6.0f / 16.0f);
            tr[dx] = v;
        }
    }

    const v128_t k0 = wasm_f32x4_splat(1.0f / 16.0f);
    const v128_t k1 = wasm_f32x4_splat(4.0f / 16.0f);
    const v128_t k2 = wasm_f32x4_splat(6.0f / 16.0f);

    for (int dy = 0; dy < dh; ++dy) {
        int sy = dy * 2;
        const float* r_2 = tmp + clamp_i(sy - 2, 0, sh - 1) * dw;
        const float* r_1 = tmp + clamp_i(sy - 1, 0, sh - 1) * dw;
        const float* r0  = tmp + clamp_i(sy,     0, sh - 1) * dw;
        const float* r1  = tmp + clamp_i(sy + 1, 0, sh - 1) * dw;
        const float* r2  = tmp + clamp_i(sy + 2, 0, sh - 1) * dw;
        float* dr = dst.data + dy * dw;

        int dx = 0;
        for (; dx + 4 <= dw; dx += 4) {
            v128_t sum = wasm_f32x4_mul(k2, wasm_v128_load(r0 + dx));
            sum = wasm_f32x4_relaxed_madd(k1, wasm_f32x4_add(wasm_v128_load(r_1 + dx), wasm_v128_load(r1 + dx)), sum);
            sum = wasm_f32x4_relaxed_madd(k0, wasm_f32x4_add(wasm_v128_load(r_2 + dx), wasm_v128_load(r2 + dx)), sum);
            wasm_v128_store(dr + dx, sum);
        }
        for (; dx < dw; ++dx) {
            dr[dx] = (r_2[dx] + r2[dx]) * (1.0f / 16.0f) +
                     (r_1[dx] + r1[dx]) * (4.0f / 16.0f) +
                     r0[dx] * (6.0f / 16.0f);
        }
    }
}

static void compute_scharr_gradients(const ImageF& img, ImageF& ix, ImageF& iy) {
    const int w = img.w;
    const int h = img.h;
    ix.alloc(w, h);
    iy.alloc(w, h);

    const v128_t w3  = wasm_f32x4_splat(3.0f / 32.0f);
    const v128_t w10 = wasm_f32x4_splat(10.0f / 32.0f);

    for (int y = 1; y < h - 1; ++y) {
        const float* r_up = img.data + (y - 1) * w;
        const float* r_md = img.data + y * w;
        const float* r_dn = img.data + (y + 1) * w;
        float* gx = ix.data + y * w;
        float* gy = iy.data + y * w;

        int x = 1;
        for (; x + 4 <= w - 1; x += 4) {
            v128_t u_l = wasm_v128_load(r_up + x - 1);
            v128_t u_c = wasm_v128_load(r_up + x);
            v128_t u_r = wasm_v128_load(r_up + x + 1);
            v128_t m_l = wasm_v128_load(r_md + x - 1);
            v128_t m_r = wasm_v128_load(r_md + x + 1);
            v128_t d_l = wasm_v128_load(r_dn + x - 1);
            v128_t d_c = wasm_v128_load(r_dn + x);
            v128_t d_r = wasm_v128_load(r_dn + x + 1);

            v128_t sx = wasm_f32x4_mul(w10, wasm_f32x4_sub(m_r, m_l));
            sx = wasm_f32x4_relaxed_madd(w3, wasm_f32x4_add(wasm_f32x4_sub(u_r, u_l), wasm_f32x4_sub(d_r, d_l)), sx);
            wasm_v128_store(gx + x, sx);

            v128_t sy = wasm_f32x4_mul(w10, wasm_f32x4_sub(d_c, u_c));
            sy = wasm_f32x4_relaxed_madd(w3, wasm_f32x4_add(wasm_f32x4_sub(d_l, u_l), wasm_f32x4_sub(d_r, u_r)), sy);
            wasm_v128_store(gy + x, sy);
        }
        for (; x < w - 1; ++x) {
            gx[x] = (3.0f * (r_up[x + 1] - r_up[x - 1] + r_dn[x + 1] - r_dn[x - 1]) +
                     10.0f * (r_md[x + 1] - r_md[x - 1])) * (1.0f / 32.0f);
            gy[x] = (3.0f * (r_dn[x - 1] - r_up[x - 1] + r_dn[x + 1] - r_up[x + 1]) +
                     10.0f * (r_dn[x] - r_up[x])) * (1.0f / 32.0f);
        }
    }
}

void build_pyramid(const ImageF& src, Pyramid& pyr) {
    pyr.lvl[0].img.alloc(src.w, src.h);
    memcpy(pyr.lvl[0].img.data, src.data, static_cast<size_t>(src.w) * src.h * sizeof(float));
    compute_scharr_gradients(pyr.lvl[0].img, pyr.lvl[0].ix, pyr.lvl[0].iy);

    float* tmp = static_cast<float*>(glorp_malloc(static_cast<size_t>(src.w) * src.h * sizeof(float)));
    for (int l = 1; l < kPyrLevels; ++l) {
        int nw = pyr.lvl[l - 1].img.w >> 1;
        int nh = pyr.lvl[l - 1].img.h >> 1;
        pyr.lvl[l].img.alloc(nw, nh);
        downsample_2x_relaxed(pyr.lvl[l - 1].img, pyr.lvl[l].img, tmp);
        compute_scharr_gradients(pyr.lvl[l].img, pyr.lvl[l].ix, pyr.lvl[l].iy);
    }
    glorp_free(tmp);
}

void free_pyramid(Pyramid& pyr) {
    for (int l = 0; l < kPyrLevels; ++l) {
        glorp_free(pyr.lvl[l].img.data);
        glorp_free(pyr.lvl[l].ix.data);
        glorp_free(pyr.lvl[l].iy.data);
    }
}

} // namespace klt
