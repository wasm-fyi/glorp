#include "farneback.hpp"
#include <math.h>
#include <stdlib.h>
#include <wasm_simd128.h>

/*
 * Farnebäck 2nd-order local polynomial expansion:
 * Approximates f(x, y) around each pixel in a Gaussian-weighted window
 * by c + bx*x + by*y + axx*x^2 + ayy*y^2 + axy*x*y using separable
 * weighted polynomial moments + normalized convolution inverse.
 */

static inline int clamp_i(int v, int lo, int hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

void poly_expand_2d(const ImageF32 &img, PolyField &out, int poly_n, float poly_sigma) {
    int r = poly_n / 2;
    if (r < 2) r = 2;
    if (r > 4) r = 4;
    int ksize = 2 * r + 1;

    float g[9], xg[9], x2g[9];
    float g_sum = 0.0f;
    for (int i = -r; i <= r; i++) {
        float x = (float)i;
        float w = expf(-(x * x) / (2.0f * poly_sigma * poly_sigma));
        g[i + r] = w;
        g_sum += w;
    }
    for (int i = 0; i < ksize; i++) {
        float x = (float)(i - r);
        g[i] /= g_sum;
        xg[i] = x * g[i];
        x2g[i] = x * x * g[i];
    }

    /* Separable moment sums for Gaussian applicability on orthogonal monomials */
    float s_1 = 0.0f, s_x2 = 0.0f, s_x4 = 0.0f;
    for (int i = 0; i < ksize; i++) {
        float x = (float)(i - r);
        s_1  += g[i];
        s_x2 += x * x * g[i];
        s_x4 += x * x * x * x * g[i];
    }
    /* On normalized 2D separable Gaussian weights:
     * M[c, axx, ayy] = [[1, s_x2, s_x2], [s_x2, s_x4, s_x2^2], [s_x2, s_x2^2, s_x4]]
     * M[bx] = s_x2, M[by] = s_x2, M[axy] = s_x2^2
     */
    (void)s_1;
    float inv_s2 = 1.0f / (s_x2 + 1e-8f);
    float inv_s4_diag = 1.0f / (s_x4 - s_x2 * s_x2 + 1e-8f);
    float det_ca = 1.0f * (s_x4 + s_x2 * s_x2) - 2.0f * s_x2 * s_x2;
    float inv_det_ca = 1.0f / (det_ca + 1e-8f);

    int w = img.w;
    int h = img.h;
    size_t n = (size_t)w * (size_t)h;

    /* Horizontal moments: h0 = g*f, h1 = xg*f, h2 = x2g*f */
    float *h0 = (float *)malloc(n * sizeof(float));
    float *h1 = (float *)malloc(n * sizeof(float));
    float *h2 = (float *)malloc(n * sizeof(float));

    for (int y = 0; y < h; y++) {
        const float *row = &img.data[(size_t)y * (size_t)w];
        float *o0 = &h0[(size_t)y * (size_t)w];
        float *o1 = &h1[(size_t)y * (size_t)w];
        float *o2 = &h2[(size_t)y * (size_t)w];

        for (int x = 0; x < w; x++) {
            float m0 = 0.0f, m1 = 0.0f, m2 = 0.0f;
            for (int k = -r; k <= r; k++) {
                float v = row[clamp_i(x + k, 0, w - 1)];
                int ki = k + r;
                m0 += g[ki] * v;
                m1 += xg[ki] * v;
                m2 += x2g[ki] * v;
            }
            o0[x] = m0;
            o1[x] = m1;
            o2[x] = m2;
        }
    }

    /* Vertical moments + analytical 6-coef least-squares solution */
    v128_t v_inv_s2 = wasm_f32x4_splat(inv_s2);
    v128_t v_inv_xy = wasm_f32x4_splat(inv_s2 * inv_s2);

    for (int y = 0; y < h; y++) {
        size_t row_off = (size_t)y * (size_t)w;
        int x = 0;
        for (; x + 4 <= w; x += 4) {
            v128_t r00 = wasm_f32x4_splat(0.0f);
            v128_t r10 = wasm_f32x4_splat(0.0f);
            v128_t r01 = wasm_f32x4_splat(0.0f);
            v128_t r20 = wasm_f32x4_splat(0.0f);
            v128_t r02 = wasm_f32x4_splat(0.0f);
            v128_t r11 = wasm_f32x4_splat(0.0f);

            for (int k = -r; k <= r; k++) {
                size_t sy = (size_t)clamp_i(y + k, 0, h - 1) * (size_t)w + (size_t)x;
                int ki = k + r;
                v128_t vg  = wasm_f32x4_splat(g[ki]);
                v128_t vxg = wasm_f32x4_splat(xg[ki]);
                v128_t vx2 = wasm_f32x4_splat(x2g[ki]);

                v128_t a0 = wasm_v128_load(&h0[sy]);
                v128_t a1 = wasm_v128_load(&h1[sy]);
                v128_t a2 = wasm_v128_load(&h2[sy]);

                r00 = wasm_f32x4_relaxed_madd(a0, vg, r00);
                r10 = wasm_f32x4_relaxed_madd(a1, vg, r10);
                r01 = wasm_f32x4_relaxed_madd(a0, vxg, r01);
                r20 = wasm_f32x4_relaxed_madd(a2, vg, r20);
                r02 = wasm_f32x4_relaxed_madd(a0, vx2, r02);
                r11 = wasm_f32x4_relaxed_madd(a1, vxg, r11);
            }

            v128_t v_bx  = wasm_f32x4_mul(r10, v_inv_s2);
            v128_t v_by  = wasm_f32x4_mul(r01, v_inv_s2);
            v128_t v_axy = wasm_f32x4_mul(r11, v_inv_xy);

            wasm_v128_store(&out.bx[row_off + (size_t)x], v_bx);
            wasm_v128_store(&out.by[row_off + (size_t)x], v_by);
            wasm_v128_store(&out.axy[row_off + (size_t)x], v_axy);

            /* Coupled 3x3 system for (c, axx, ayy) */
            v128_t sum_2 = wasm_f32x4_add(r20, r02);
            v128_t dif_2 = wasm_f32x4_sub(r20, r02);

            v128_t v_c = wasm_f32x4_mul(
                wasm_f32x4_sub(
                    wasm_f32x4_mul(r00, wasm_f32x4_splat(s_x4 + s_x2 * s_x2)),
                    wasm_f32x4_mul(sum_2, wasm_f32x4_splat(s_x2))
                ),
                wasm_f32x4_splat(inv_det_ca)
            );
            v128_t v_aplus = wasm_f32x4_mul(
                wasm_f32x4_sub(sum_2, wasm_f32x4_mul(r00, wasm_f32x4_splat(2.0f * s_x2))),
                wasm_f32x4_splat(inv_det_ca)
            );
            v128_t v_adiff = wasm_f32x4_mul(dif_2, wasm_f32x4_splat(inv_s4_diag));
            v128_t v_half = wasm_f32x4_splat(0.5f);
            v128_t v_axx = wasm_f32x4_mul(wasm_f32x4_add(v_aplus, v_adiff), v_half);
            v128_t v_ayy = wasm_f32x4_mul(wasm_f32x4_sub(v_aplus, v_adiff), v_half);

            wasm_v128_store(&out.c[row_off + (size_t)x], v_c);
            wasm_v128_store(&out.axx[row_off + (size_t)x], v_axx);
            wasm_v128_store(&out.ayy[row_off + (size_t)x], v_ayy);
        }

        for (; x < w; x++) {
            float r00 = 0.0f, r10 = 0.0f, r01 = 0.0f, r20 = 0.0f, r02 = 0.0f, r11 = 0.0f;
            for (int k = -r; k <= r; k++) {
                size_t sy = (size_t)clamp_i(y + k, 0, h - 1) * (size_t)w + (size_t)x;
                int ki = k + r;
                r00 += g[ki] * h0[sy];
                r10 += g[ki] * h1[sy];
                r01 += xg[ki] * h0[sy];
                r20 += g[ki] * h2[sy];
                r02 += x2g[ki] * h0[sy];
                r11 += xg[ki] * h1[sy];
            }
            size_t dst = row_off + (size_t)x;
            out.bx[dst] = r10 * inv_s2;
            out.by[dst] = r01 * inv_s2;
            out.axy[dst] = r11 * inv_s2 * inv_s2;
            float sum_2 = r20 + r02;
            float dif_2 = r20 - r02;
            out.c[dst] = (r00 * (s_x4 + s_x2 * s_x2) - sum_2 * s_x2) * inv_det_ca;
            float a_plus = (sum_2 - 2.0f * s_x2 * r00) * inv_det_ca;
            float a_diff = dif_2 * inv_s4_diag;
            out.axx[dst] = 0.5f * (a_plus + a_diff);
            out.ayy[dst] = 0.5f * (a_plus - a_diff);
        }
    }

    free(h0);
    free(h1);
    free(h2);
}
