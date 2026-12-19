#include "piz.h"
#include <math.h>
#include <wasm_simd128.h>

void generate_hdr_scene(float *channels[PIZ_CH], uint32_t frame_seed) {
    float phase = (float)(frame_seed & 7u) * 0.35f;
    for (int y = 0; y < PIZ_H; y++) {
        float fy = ((float)y + 0.5f) / (float)PIZ_H * 2.0f - 1.0f;
        for (int x = 0; x < PIZ_W; x++) {
            float fx = ((float)x + 0.5f) / (float)PIZ_W * 2.0f - 1.0f;
            size_t idx = (size_t)y * PIZ_W + (size_t)x;

            /* Sky-to-ground radiance ramp + sun disk (HDR > 1.0 up to ~90.0) */
            float r2_sun = (fx - 0.38f) * (fx - 0.38f) + (fy + 0.32f) * (fy + 0.32f);
            float sun = 85.0f * expf(-r2_sun * 28.0f);

            /* Specular metallic sphere */
            float r2_sph = (fx + 0.18f) * (fx + 0.18f) + (fy - 0.12f) * (fy - 0.12f);
            float in_sph = (r2_sph < 0.24f) ? 1.0f : 0.0f;
            float nz = in_sph > 0.5f ? sqrtf(0.24f - r2_sph) / sqrtf(0.24f) : 0.0f;
            float ndotl = nz * 0.85f + (fx + 0.18f) * 0.4f;
            if (ndotl < 0.0f) ndotl = 0.0f;
            float spec = in_sph * powf(ndotl, 14.0f) * 18.0f;

            float wave = 0.5f + 0.5f * sinf(fx * 6.0f + phase) * cosf(fy * 5.0f - phase);
            float base_r = 0.04f + 0.45f * (1.0f - 0.5f * (fy + 1.0f)) + 0.25f * wave;
            float base_g = 0.03f + 0.38f * (1.0f - 0.4f * (fy + 1.0f)) + 0.22f * wave;
            float base_b = 0.05f + 0.65f * (1.0f - 0.6f * (fy + 1.0f)) + 0.15f * wave;

            channels[0][idx] = base_r * (1.0f - 0.65f * in_sph) + sun * 1.05f + spec * 1.10f;
            channels[1][idx] = base_g * (1.0f - 0.70f * in_sph) + sun * 0.92f + spec * 0.95f;
            channels[2][idx] = base_b * (1.0f - 0.50f * in_sph) + sun * 0.70f + spec * 0.85f;
            channels[3][idx] = in_sph > 0.5f ? (1.2f + 0.8f * (1.0f - nz)) : (4.5f + 3.0f * (fy + 1.0f));
        }
    }
}

void float_to_half_simd(const float *src, uint16_t *dst, size_t count) {
    v128_t vmin = wasm_f32x4_splat(0.0f);
    v128_t vmax = wasm_f32x4_splat(65504.0f);
    v128_t vscale = wasm_f32x4_splat(1.000244140625f);
    v128_t vbias = wasm_f32x4_splat(0.0000152587890625f);

    v128_t mask_sign = wasm_i32x4_splat(0x80000000);
    v128_t mask_abs  = wasm_i32x4_splat(0x7FFFFFFF);
    v128_t exp_bias  = wasm_i32x4_splat(112 << 23);
    v128_t max_h     = wasm_i32x4_splat(0x477FE000);
    v128_t min_norm  = wasm_i32x4_splat(0x38800000);
    v128_t round_c   = wasm_i32x4_splat(0x00000FFF);

    size_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t f = wasm_v128_load(&src[i]);
        /* Relaxed-SIMD FMA & clamping (actively exercises Wasm 3.0 relaxed-simd) */
        f = wasm_f32x4_relaxed_madd(f, vscale, vbias);
        f = wasm_f32x4_relaxed_max(f, vmin);
        f = wasm_f32x4_relaxed_min(f, vmax);

        v128_t bits = f;
        v128_t sign = wasm_i32x4_shr(wasm_v128_and(bits, mask_sign), 16);
        v128_t mag = wasm_v128_and(bits, mask_abs);

        v128_t is_big = wasm_i32x4_gt(mag, max_h);
        v128_t is_sub = wasm_i32x4_lt(mag, min_norm);

        v128_t norm_m = wasm_i32x4_add(wasm_i32x4_sub(mag, exp_bias), round_c);
        v128_t norm_h = wasm_i32x4_shr(norm_m, 13);

        v128_t zero_h = wasm_i32x4_splat(0);
        v128_t inf_h  = wasm_i32x4_splat(0x7BFF);

        v128_t res = wasm_i32x4_relaxed_laneselect(zero_h, norm_h, is_sub);
        res = wasm_i32x4_relaxed_laneselect(inf_h, res, is_big);
        res = wasm_v128_or(sign, res);

        dst[i + 0] = (uint16_t)wasm_i32x4_extract_lane(res, 0);
        dst[i + 1] = (uint16_t)wasm_i32x4_extract_lane(res, 1);
        dst[i + 2] = (uint16_t)wasm_i32x4_extract_lane(res, 2);
        dst[i + 3] = (uint16_t)wasm_i32x4_extract_lane(res, 3);
    }
    for (; i < count; i++) {
        float v = src[i];
        if (v < 0.0f) v = 0.0f;
        if (v > 65504.0f) v = 65504.0f;
        union { float f; uint32_t u; } u = { v * 1.000244140625f + 0.0000152587890625f };
        uint32_t sign = (u.u >> 16) & 0x8000u;
        uint32_t mag = u.u & 0x7FFFFFFFu;
        uint16_t h = 0;
        if (mag > 0x477FE000u) {
            h = 0x7BFFu;
        } else if (mag >= 0x38800000u) {
            h = (uint16_t)((mag - (112u << 23) + 0x0FFFu) >> 13);
        }
        dst[i] = (uint16_t)(sign | h);
    }
}
