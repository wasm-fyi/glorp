#include "p010_simd.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

/* Convert IEEE-754 binary32 float to binary16 half-float bits */
static inline uint16_t f32_to_f16(float f) {
    uint32_t x;
    memcpy(&x, &f, 4);
    uint32_t sign = (x >> 16) & 0x8000u;
    uint32_t exp = (x >> 23) & 0xffu;
    uint32_t mant = x & 0x7fffffu;

    if (exp == 0xffu) {
        return (uint16_t)(sign | 0x7c00u | (mant ? 0x0200u : 0u));
    }
    int32_t new_exp = (int32_t)exp - 127 + 15;
    if (new_exp >= 31) {
        return (uint16_t)(sign | 0x7c00u);
    }
    if (new_exp <= 0) {
        if (new_exp < -10) return (uint16_t)sign;
        mant |= 0x800000u;
        uint32_t shift = (uint32_t)(14 - new_exp);
        return (uint16_t)(sign | (mant >> shift));
    }
    return (uint16_t)(sign | ((uint32_t)new_exp << 10) | (mant >> 13));
}

static inline float clamp01(float v) {
    if (v < 0.0f) return 0.0f;
    if (v > 1.0f) return 1.0f;
    return v;
}

/* SMPTE ST 2084 PQ inverse EOTF -> linear scene light scaled to [0, 100] (10000 nits / 100) */
static inline float pq_eotf_linear(float e) {
    if (e <= 0.0f) return 0.0f;
    const float m1_inv = 1.0f / 0.1593017578125f;
    const float m2_inv = 1.0f / 78.84375f;
    const float c1 = 0.8359375f;
    const float c2 = 18.8515625f;
    const float c3 = 18.6875f;
    float p = powf(e, m2_inv);
    float num = p - c1;
    if (num <= 0.0f) return 0.0f;
    float den = c2 - c3 * p;
    if (den <= 1e-6f) den = 1e-6f;
    return powf(num / den, m1_inv) * 100.0f;
}

void p010_unpack_shift_and_upsample_row(
    const uint16_t *y_row,
    const uint16_t *uv_row0,
    const uint16_t *uv_row1,
    float *y_norm_out,
    float *cb_norm_out,
    float *cr_norm_out,
    int32_t width,
    int32_t y_is_odd
) {
    /* Unpack P010 Y samples: (sample >> 6) using u16x8 SIMD shift lanes */
    const v128_t y_bias = wasm_i32x4_splat(64);
    const v128_t y_scale = wasm_f32x4_splat(1.0f / 876.0f);

    int32_t x = 0;
    for (; x + 7 < width; x += 8) {
        v128_t raw = wasm_v128_load(y_row + x);
        v128_t u10 = wasm_u16x8_shr(raw, 6);

        v128_t lo = wasm_i32x4_sub(wasm_u32x4_extend_low_u16x8(u10), y_bias);
        v128_t hi = wasm_i32x4_sub(wasm_u32x4_extend_high_u16x8(u10), y_bias);

        v128_t flo = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(lo), y_scale);
        v128_t fhi = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(hi), y_scale);

        wasm_v128_store(y_norm_out + x, flo);
        wasm_v128_store(y_norm_out + x + 4, fhi);
    }
    for (; x < width; ++x) {
        int32_t y10 = (int32_t)(y_row[x] >> 6) - 64;
        y_norm_out[x] = (float)y10 * (1.0f / 876.0f);
    }

    /* Unpack P010 interleaved 4:2:0 UV plane (>> 6) with bilinear Chroma upsampling */
    const int32_t uv_w = width >> 1;
    const float w_row0 = y_is_odd ? 0.25f : 0.75f;
    const float w_row1 = 1.0f - w_row0;
    const float inv_chroma = 1.0f / 896.0f;

    for (int32_t cx = 0; cx < uv_w; ++cx) {
        int32_t cx_next = (cx + 1 < uv_w) ? (cx + 1) : cx;
        uint16_t u00 = uv_row0[cx * 2 + 0] >> 6;
        uint16_t v00 = uv_row0[cx * 2 + 1] >> 6;
        uint16_t u01 = uv_row0[cx_next * 2 + 0] >> 6;
        uint16_t v01 = uv_row0[cx_next * 2 + 1] >> 6;

        uint16_t u10 = uv_row1[cx * 2 + 0] >> 6;
        uint16_t v10 = uv_row1[cx * 2 + 1] >> 6;
        uint16_t u11 = uv_row1[cx_next * 2 + 0] >> 6;
        uint16_t v11 = uv_row1[cx_next * 2 + 1] >> 6;

        /* Left sample (2*cx) aligned horizontally with chroma site */
        float cb_even = w_row0 * (float)u00 + w_row1 * (float)u10;
        float cr_even = w_row0 * (float)v00 + w_row1 * (float)v10;
        /* Right sample (2*cx + 1) midpoint between cx and cx+1 */
        float cb_odd = w_row0 * 0.5f * ((float)u00 + (float)u01) +
                       w_row1 * 0.5f * ((float)u10 + (float)u11);
        float cr_odd = w_row0 * 0.5f * ((float)v00 + (float)v01) +
                       w_row1 * 0.5f * ((float)v10 + (float)v11);

        cb_norm_out[cx * 2 + 0] = (cb_even - 512.0f) * inv_chroma;
        cr_norm_out[cx * 2 + 0] = (cr_even - 512.0f) * inv_chroma;
        cb_norm_out[cx * 2 + 1] = (cb_odd - 512.0f) * inv_chroma;
        cr_norm_out[cx * 2 + 1] = (cr_odd - 512.0f) * inv_chroma;
    }
}

/* BT.2020 limited-range YCbCr -> R'G'B' -> PQ linear RGB f32 + f16 */
void bt2020_yuv_to_pq_rgb_f32_and_f16(
    const float *y_norm,
    const float *cb_norm,
    const float *cr_norm,
    float *rgb_f32_out,
    uint16_t *rgb_f16_out,
    int32_t count
) {
    /* BT.2020 NCL coefficients:
     * R' = Y + 1.4746 * Cr
     * G' = Y - 0.1645531268 * Cb - 0.5713531268 * Cr
     * B' = Y + 1.8814 * Cb
     */
    const v128_t k_r_cr = wasm_f32x4_splat(1.4746f);
    const v128_t k_g_cb = wasm_f32x4_splat(-0.1645531268f);
    const v128_t k_g_cr = wasm_f32x4_splat(-0.5713531268f);
    const v128_t k_b_cb = wasm_f32x4_splat(1.8814f);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);

    int32_t i = 0;
    for (; i + 3 < count; i += 4) {
        v128_t vy = wasm_v128_load(y_norm + i);
        v128_t vcb = wasm_v128_load(cb_norm + i);
        v128_t vcr = wasm_v128_load(cr_norm + i);

        v128_t vr = wasm_f32x4_add(vy, wasm_f32x4_mul(k_r_cr, vcr));
        v128_t vg = wasm_f32x4_add(vy, wasm_f32x4_add(wasm_f32x4_mul(k_g_cb, vcb), wasm_f32x4_mul(k_g_cr, vcr)));
        v128_t vb = wasm_f32x4_add(vy, wasm_f32x4_mul(k_b_cb, vcb));

        vr = wasm_f32x4_min(wasm_f32x4_max(vr, v_zero), v_one);
        vg = wasm_f32x4_min(wasm_f32x4_max(vg, v_zero), v_one);
        vb = wasm_f32x4_min(wasm_f32x4_max(vb, v_zero), v_one);

        float rr[4], gg[4], bb[4];
        wasm_v128_store(rr, vr);
        wasm_v128_store(gg, vg);
        wasm_v128_store(bb, vb);

        for (int lane = 0; lane < 4; ++lane) {
            int32_t idx = (i + lane) * 3;
            float lr = pq_eotf_linear(rr[lane]);
            float lg = pq_eotf_linear(gg[lane]);
            float lb = pq_eotf_linear(bb[lane]);

            rgb_f32_out[idx + 0] = lr;
            rgb_f32_out[idx + 1] = lg;
            rgb_f32_out[idx + 2] = lb;

            rgb_f16_out[idx + 0] = f32_to_f16(lr);
            rgb_f16_out[idx + 1] = f32_to_f16(lg);
            rgb_f16_out[idx + 2] = f32_to_f16(lb);
        }
    }

    for (; i < count; ++i) {
        float y = y_norm[i];
        float cb = cb_norm[i];
        float cr = cr_norm[i];
        float lr = pq_eotf_linear(clamp01(y + 1.4746f * cr));
        float lg = pq_eotf_linear(clamp01(y - 0.1645531268f * cb - 0.5713531268f * cr));
        float lb = pq_eotf_linear(clamp01(y + 1.8814f * cb));

        int32_t idx = i * 3;
        rgb_f32_out[idx + 0] = lr;
        rgb_f32_out[idx + 1] = lg;
        rgb_f32_out[idx + 2] = lb;

        rgb_f16_out[idx + 0] = f32_to_f16(lr);
        rgb_f16_out[idx + 1] = f32_to_f16(lg);
        rgb_f16_out[idx + 2] = f32_to_f16(lb);
    }
}

void bulk_copy_u16(uint16_t *dst, const uint16_t *src, int32_t count) {
    memcpy(dst, src, (size_t)count * sizeof(uint16_t));
}
