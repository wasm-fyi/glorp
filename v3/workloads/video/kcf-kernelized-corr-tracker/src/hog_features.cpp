#include "kcf.hpp"
#include <math.h>
#include <wasm_simd128.h>

void build_hann_window_2d(float *hann_out) {
    const float two_pi = 2.0f * (float)M_PI;
    float w1d[KCF_N];
    for (int i = 0; i < KCF_N; i++) {
        w1d[i] = 0.5f * (1.0f - cosf(two_pi * (float)i / (float)(KCF_N - 1)));
    }
    for (int y = 0; y < KCF_N; y++) {
        for (int x = 0; x < KCF_N; x++) {
            hann_out[y * KCF_N + x] = w1d[y] * w1d[x];
        }
    }
}

static inline float sample_bilinear_clamped(const float *frame, float sx, float sy) {
    if (sx < 0.0f) sx = 0.0f;
    if (sy < 0.0f) sy = 0.0f;
    if (sx > (float)(VIDEO_W - 1)) sx = (float)(VIDEO_W - 1);
    if (sy > (float)(VIDEO_H - 1)) sy = (float)(VIDEO_H - 1);

    int x0 = (int)sx;
    int y0 = (int)sy;
    int x1 = (x0 + 1 < VIDEO_W) ? (x0 + 1) : x0;
    int y1 = (y0 + 1 < VIDEO_H) ? (y0 + 1) : y0;
    float fx = sx - (float)x0;
    float fy = sy - (float)y0;

    float v00 = frame[y0 * VIDEO_W + x0];
    float v10 = frame[y0 * VIDEO_W + x1];
    float v01 = frame[y1 * VIDEO_W + x0];
    float v11 = frame[y1 * VIDEO_W + x1];

    float top = v00 + fx * (v10 - v00);
    float bot = v01 + fx * (v11 - v01);
    return top + fy * (bot - top);
}

void extract_windowed_features(const float *frame, const BBox &roi, float padding,
                               const float *hann_2d, float *patch_buf, float *feat_out) {
    float win_w = roi.w * (1.0f + padding);
    float win_h = roi.h * (1.0f + padding);
    float x_start = roi.cx - 0.5f * win_w;
    float y_start = roi.cy - 0.5f * win_h;
    float step_x = win_w / (float)KCF_N;
    float step_y = win_h / (float)KCF_N;

    float mean = 0.0f;
    for (int py = 0; py < KCF_N; py++) {
        float sy = y_start + ((float)py + 0.5f) * step_y;
        for (int px = 0; px < KCF_N; px++) {
            float sx = x_start + ((float)px + 0.5f) * step_x;
            float val = sample_bilinear_clamped(frame, sx, sy) * (1.0f / 255.0f);
            patch_buf[py * KCF_N + px] = val;
            mean += val;
        }
    }
    mean *= (1.0f / (float)KCF_AREA);

    /* Channel 0: zero-mean normalized luma multiplied by Hann window using relaxed SIMD */
    const v128_t v_mean = wasm_f32x4_splat(mean);
    for (int i = 0; i < KCF_AREA; i += 4) {
        v128_t p = wasm_v128_load(&patch_buf[i]);
        v128_t h = wasm_v128_load(&hann_2d[i]);
        v128_t centered = wasm_f32x4_sub(p, v_mean);
        v128_t w = wasm_f32x4_mul(centered, h);
        wasm_v128_store(&feat_out[i], w);
    }

    /* Channels 1..8: 8-orientation soft-binned gradient histogram features (FHOG-style) */
    static const float dir_cos[8] = {
        1.0f, 0.70710678f, 0.0f, -0.70710678f, -1.0f, -0.70710678f, 0.0f, 0.70710678f
    };
    static const float dir_sin[8] = {
        0.0f, 0.70710678f, 1.0f, 0.70710678f, 0.0f, -0.70710678f, -1.0f, -0.70710678f
    };

    for (int py = 0; py < KCF_N; py++) {
        int ym = (py > 0) ? (py - 1) : 0;
        int yp = (py + 1 < KCF_N) ? (py + 1) : (KCF_N - 1);
        for (int px = 0; px < KCF_N; px++) {
            int xm = (px > 0) ? (px - 1) : 0;
            int xp = (px + 1 < KCF_N) ? (px + 1) : (KCF_N - 1);
            float gx = patch_buf[py * KCF_N + xp] - patch_buf[py * KCF_N + xm];
            float gy = patch_buf[yp * KCF_N + px] - patch_buf[ym * KCF_N + px];
            float mag = sqrtf(gx * gx + gy * gy) + 1e-6f;
            float inv_mag = 1.0f / mag;
            float ux = gx * inv_mag;
            float uy = gy * inv_mag;
            float hw = hann_2d[py * KCF_N + px];
            int idx = py * KCF_N + px;

            /* Soft orientation projection onto 8 bins using relaxed SIMD FMA */
            v128_t v_ux = wasm_f32x4_splat(ux);
            v128_t v_uy = wasm_f32x4_splat(uy);
            v128_t v_scale = wasm_f32x4_splat(mag * hw);
            v128_t v_zero = wasm_f32x4_splat(0.0f);

            v128_t proj0 = wasm_f32x4_relaxed_madd(v_ux, wasm_v128_load(&dir_cos[0]),
                                                   wasm_f32x4_mul(v_uy, wasm_v128_load(&dir_sin[0])));
            v128_t proj1 = wasm_f32x4_relaxed_madd(v_ux, wasm_v128_load(&dir_cos[4]),
                                                   wasm_f32x4_mul(v_uy, wasm_v128_load(&dir_sin[4])));
            proj0 = wasm_f32x4_mul(wasm_f32x4_relaxed_max(v_zero, proj0), v_scale);
            proj1 = wasm_f32x4_mul(wasm_f32x4_relaxed_max(v_zero, proj1), v_scale);

            feat_out[1 * KCF_AREA + idx] = wasm_f32x4_extract_lane(proj0, 0);
            feat_out[2 * KCF_AREA + idx] = wasm_f32x4_extract_lane(proj0, 1);
            feat_out[3 * KCF_AREA + idx] = wasm_f32x4_extract_lane(proj0, 2);
            feat_out[4 * KCF_AREA + idx] = wasm_f32x4_extract_lane(proj0, 3);
            feat_out[5 * KCF_AREA + idx] = wasm_f32x4_extract_lane(proj1, 0);
            feat_out[6 * KCF_AREA + idx] = wasm_f32x4_extract_lane(proj1, 1);
            feat_out[7 * KCF_AREA + idx] = wasm_f32x4_extract_lane(proj1, 2);
            feat_out[8 * KCF_AREA + idx] = wasm_f32x4_extract_lane(proj1, 3);
        }
    }
}
