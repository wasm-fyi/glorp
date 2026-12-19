#include "flow.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static float sample_bilinear(const float *img, float x, float y) {
    if (x < 0.0f) x = 0.0f;
    if (y < 0.0f) y = 0.0f;
    if (x > (float)(HS_W - 1)) x = (float)(HS_W - 1);
    if (y > (float)(HS_H - 1)) y = (float)(HS_H - 1);

    int x0 = (int)floorf(x);
    int y0 = (int)floorf(y);
    int x1 = x0 + 1 < HS_W ? x0 + 1 : x0;
    int y1 = y0 + 1 < HS_H ? y0 + 1 : y0;
    float fx = x - (float)x0;
    float fy = y - (float)y0;

    float v00 = img[y0 * HS_W + x0];
    float v10 = img[y0 * HS_W + x1];
    float v01 = img[y1 * HS_W + x0];
    float v11 = img[y1 * HS_W + x1];

    float top = v00 + (v10 - v00) * fx;
    float bot = v01 + (v11 - v01) * fx;
    return top + (bot - top) * fy;
}

static void smooth_3x3_simd(const float *src, float *dst) {
    const v128_t w_c = wasm_f32x4_splat(0.25f);
    const v128_t w_a = wasm_f32x4_splat(0.125f);
    const v128_t w_d = wasm_f32x4_splat(0.0625f);

    for (int y = 0; y < HS_H; y++) {
        int ym = y > 0 ? y - 1 : 0;
        int yp = y + 1 < HS_H ? y + 1 : HS_H - 1;
        const float *r0 = src + ym * HS_W;
        const float *r1 = src + y * HS_W;
        const float *r2 = src + yp * HS_W;
        float *out = dst + y * HS_W;

        out[0] = r1[0];
        int x = 1;
        for (; x + 4 <= HS_W - 1; x += 4) {
            v128_t c  = wasm_v128_load(r1 + x);
            v128_t ax = wasm_f32x4_add(
                wasm_f32x4_add(wasm_v128_load(r1 + x - 1), wasm_v128_load(r1 + x + 1)),
                wasm_f32x4_add(wasm_v128_load(r0 + x), wasm_v128_load(r2 + x)));
            v128_t dg = wasm_f32x4_add(
                wasm_f32x4_add(wasm_v128_load(r0 + x - 1), wasm_v128_load(r0 + x + 1)),
                wasm_f32x4_add(wasm_v128_load(r2 + x - 1), wasm_v128_load(r2 + x + 1)));
            v128_t sum = wasm_f32x4_add(
                wasm_f32x4_mul(c, w_c),
                wasm_f32x4_add(wasm_f32x4_mul(ax, w_a), wasm_f32x4_mul(dg, w_d)));
            wasm_v128_store(out + x, sum);
        }
        for (; x < HS_W - 1; x++) {
            out[x] = 0.25f * r1[x]
                   + 0.125f * (r1[x - 1] + r1[x + 1] + r0[x] + r2[x])
                   + 0.0625f * (r0[x - 1] + r0[x + 1] + r2[x - 1] + r2[x + 1]);
        }
        out[HS_W - 1] = r1[HS_W - 1];
    }
}

void hs_generate_sequence(HSContext *ctx, uint32_t variant) {
    float z = 0.37f + 0.53f * (float)variant;
    float *raw0 = (float *)glorp_malloc(HS_N * sizeof(float));
    float *raw1 = (float *)glorp_malloc(HS_N * sizeof(float));

    for (int y = 0; y < HS_H; y++) {
        float fy = (float)y;
        for (int x = 0; x < HS_W; x++) {
            float fx = (float)x;
            float n = stb_perlin_fbm_noise3(fx * 0.045f, fy * 0.045f, z, 2.0f, 0.5f, 3);
            float wave = 0.35f * sinf(fx * 0.13f + fy * 0.07f) + 0.25f * cosf(fy * 0.15f - fx * 0.05f);
            float val = 128.0f + 56.0f * n + 32.0f * wave;
            if (val < 0.0f) val = 0.0f;
            if (val > 255.0f) val = 255.0f;
            raw0[y * HS_W + x] = val;

            // Smooth ground-truth vortex + translation flow
            float nx = (fx - 64.0f) / 64.0f;
            float ny = (fy - 64.0f) / 64.0f;
            float r2 = nx * nx + ny * ny;
            float damp = expf(-1.2f * r2);
            if (variant == 0) {
                ctx->gt_u[y * HS_W + x] = (0.75f - 1.15f * ny) * damp + 0.35f;
                ctx->gt_v[y * HS_W + x] = (0.45f + 1.15f * nx) * damp - 0.20f;
            } else {
                ctx->gt_u[y * HS_W + x] = (1.10f * nx + 0.80f * ny) * damp - 0.30f;
                ctx->gt_v[y * HS_W + x] = (1.10f * ny - 0.80f * nx) * damp + 0.40f;
            }
        }
    }

    // Forward warp I0 -> I1 via backward sampling I0(x - u, y - v)
    for (int y = 0; y < HS_H; y++) {
        for (int x = 0; x < HS_W; x++) {
            int idx = y * HS_W + x;
            float sx = (float)x - ctx->gt_u[idx];
            float sy = (float)y - ctx->gt_v[idx];
            raw1[idx] = sample_bilinear(raw0, sx, sy);
        }
    }

    smooth_3x3_simd(raw0, ctx->i0);
    smooth_3x3_simd(raw1, ctx->i1);
}
