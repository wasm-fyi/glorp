#include "kawase.h"
#include <math.h>

static inline int32_t clampi(int32_t x, int32_t lo, int32_t hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

/* Bilinear sample on float32 RGBA mip buffer with edge clamping */
static inline v128_t sample_bilinear(const BloomMip *src, float fx, float fy) {
    float x = fx * (float)src->width - 0.5f;
    float y = fy * (float)src->height - 0.5f;
    int32_t x0 = (int32_t)floorf(x);
    int32_t y0 = (int32_t)floorf(y);
    float tx = x - (float)x0;
    float ty = y - (float)y0;

    int32_t cx0 = clampi(x0, 0, src->width - 1);
    int32_t cy0 = clampi(y0, 0, src->height - 1);
    int32_t cx1 = clampi(x0 + 1, 0, src->width - 1);
    int32_t cy1 = clampi(y0 + 1, 0, src->height - 1);

    v128_t p00 = wasm_v128_load(&src->rgba[(size_t)(cy0 * src->width + cx0) * 4u]);
    v128_t p10 = wasm_v128_load(&src->rgba[(size_t)(cy0 * src->width + cx1) * 4u]);
    v128_t p01 = wasm_v128_load(&src->rgba[(size_t)(cy1 * src->width + cx0) * 4u]);
    v128_t p11 = wasm_v128_load(&src->rgba[(size_t)(cy1 * src->width + cx1) * 4u]);

    v128_t vtx = wasm_f32x4_splat(tx);
    v128_t vty = wasm_f32x4_splat(ty);
    v128_t top = wasm_f32x4_add(p00, wasm_f32x4_mul(wasm_f32x4_sub(p10, p00), vtx));
    v128_t bot = wasm_f32x4_add(p01, wasm_f32x4_mul(wasm_f32x4_sub(p11, p01), vtx));
    return wasm_f32x4_add(top, wasm_f32x4_mul(wasm_f32x4_sub(bot, top), vty));
}

static inline float rgb_max(v128_t c) {
    float r = wasm_f32x4_extract_lane(c, 0);
    float g = wasm_f32x4_extract_lane(c, 1);
    float b = wasm_f32x4_extract_lane(c, 2);
    float m = r > g ? r : g;
    return m > b ? m : b;
}

static inline float rgb_luma(v128_t c) {
    float r = wasm_f32x4_extract_lane(c, 0);
    float g = wasm_f32x4_extract_lane(c, 1);
    float b = wasm_f32x4_extract_lane(c, 2);
    return 0.2126f * r + 0.7152f * g + 0.0722f * b;
}

static inline v128_t soft_threshold_color(v128_t c, float threshold, float knee) {
    float br = rgb_max(c);
    float rq = br - (threshold - knee);
    if (rq < 0.0f) rq = 0.0f;
    if (rq > 2.0f * knee) rq = 2.0f * knee;
    float soft = (rq * rq) / (4.0f * knee + 1e-5f);
    float contrib = (br - threshold > soft) ? (br - threshold) : soft;
    if (contrib < 0.0f) contrib = 0.0f;
    float scale = br > 1e-5f ? (contrib / br) : 0.0f;
    return wasm_f32x4_mul(c, wasm_f32x4_splat(scale));
}

/*
 * Prefilter + 2x2 Karis average downsample to suppress single-pixel HDR fireflies
 */
void kawase_prefilter_karis(
    const BloomMip *src_hdr,
    BloomMip *dst_mip0,
    float threshold,
    float soft_knee
) {
    const int32_t sw = src_hdr->width;
    const int32_t dw = dst_mip0->width;
    const int32_t dh = dst_mip0->height;

    for (int32_t dy = 0; dy < dh; dy++) {
        int32_t sy = dy * 2;
        for (int32_t dx = 0; dx < dw; dx++) {
            int32_t sx = dx * 2;
            v128_t c00 = soft_threshold_color(wasm_v128_load(&src_hdr->rgba[(size_t)(sy * sw + sx) * 4u]), threshold, soft_knee);
            v128_t c10 = soft_threshold_color(wasm_v128_load(&src_hdr->rgba[(size_t)(sy * sw + sx + 1) * 4u]), threshold, soft_knee);
            v128_t c01 = soft_threshold_color(wasm_v128_load(&src_hdr->rgba[(size_t)((sy + 1) * sw + sx) * 4u]), threshold, soft_knee);
            v128_t c11 = soft_threshold_color(wasm_v128_load(&src_hdr->rgba[(size_t)((sy + 1) * sw + sx + 1) * 4u]), threshold, soft_knee);

            float w00 = 1.0f / (1.0f + rgb_luma(c00));
            float w10 = 1.0f / (1.0f + rgb_luma(c10));
            float w01 = 1.0f / (1.0f + rgb_luma(c01));
            float w11 = 1.0f / (1.0f + rgb_luma(c11));
            float wsum = w00 + w10 + w01 + w11;

            v128_t acc = wasm_f32x4_mul(c00, wasm_f32x4_splat(w00));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(c10, wasm_f32x4_splat(w10)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(c01, wasm_f32x4_splat(w01)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(c11, wasm_f32x4_splat(w11)));
            acc = wasm_f32x4_mul(acc, wasm_f32x4_splat(1.0f / wsum));

            wasm_v128_store(&dst_mip0->rgba[(size_t)(dy * dw + dx) * 4u], acc);
        }
    }
}

/*
 * Dual Kawase 5-tap Downsample:
 *   sum = 4 * C + TL + TR + BL + BR, normalized by 1/8
 */
void kawase_downsample_pass(const BloomMip *src, BloomMip *dst, float offset) {
    const float half_px_x = (0.5f + offset) / (float)src->width;
    const float half_px_y = (0.5f + offset) / (float)src->height;
    const v128_t v4 = wasm_f32x4_splat(4.0f);
    const v128_t vinv8 = wasm_f32x4_splat(0.125f);

    for (int32_t dy = 0; dy < dst->height; dy++) {
        float v = ((float)dy + 0.5f) / (float)dst->height;
        for (int32_t dx = 0; dx < dst->width; dx++) {
            float u = ((float)dx + 0.5f) / (float)dst->width;

            v128_t c  = sample_bilinear(src, u, v);
            v128_t tl = sample_bilinear(src, u - half_px_x, v - half_px_y);
            v128_t tr = sample_bilinear(src, u + half_px_x, v - half_px_y);
            v128_t bl = sample_bilinear(src, u - half_px_x, v + half_px_y);
            v128_t br = sample_bilinear(src, u + half_px_x, v + half_px_y);

            v128_t sum = wasm_f32x4_mul(c, v4);
            sum = wasm_f32x4_add(sum, wasm_f32x4_add(tl, tr));
            sum = wasm_f32x4_add(sum, wasm_f32x4_add(bl, br));
            sum = wasm_f32x4_mul(sum, vinv8);

            wasm_v128_store(&dst->rgba[(size_t)(dy * dst->width + dx) * 4u], sum);
        }
    }
}

/*
 * Dual Kawase 8/9-tap Upsample:
 *   blur = (L + R + T + B + 2*(TL + TR + BL + BR)) / 12
 *   accumulated onto dst_larger with scatter weight
 */
void kawase_upsample_pass(
    const BloomMip *src_smaller,
    BloomMip *dst_larger,
    float offset,
    float scatter
) {
    const float hx = (0.5f + offset) / (float)src_smaller->width;
    const float hy = (0.5f + offset) / (float)src_smaller->height;
    const v128_t v2 = wasm_f32x4_splat(2.0f);
    const v128_t vinv12 = wasm_f32x4_splat(1.0f / 12.0f);
    const v128_t vscat = wasm_f32x4_splat(scatter);
    const v128_t voneminus = wasm_f32x4_splat(1.0f - scatter * 0.25f);

    for (int32_t dy = 0; dy < dst_larger->height; dy++) {
        float v = ((float)dy + 0.5f) / (float)dst_larger->height;
        for (int32_t dx = 0; dx < dst_larger->width; dx++) {
            float u = ((float)dx + 0.5f) / (float)dst_larger->width;

            v128_t l  = sample_bilinear(src_smaller, u - 2.0f * hx, v);
            v128_t r  = sample_bilinear(src_smaller, u + 2.0f * hx, v);
            v128_t t  = sample_bilinear(src_smaller, u, v - 2.0f * hy);
            v128_t b  = sample_bilinear(src_smaller, u, v + 2.0f * hy);

            v128_t tl = sample_bilinear(src_smaller, u - hx, v - hy);
            v128_t tr = sample_bilinear(src_smaller, u + hx, v - hy);
            v128_t bl = sample_bilinear(src_smaller, u - hx, v + hy);
            v128_t br = sample_bilinear(src_smaller, u + hx, v + hy);

            v128_t card = wasm_f32x4_add(wasm_f32x4_add(l, r), wasm_f32x4_add(t, b));
            v128_t diag = wasm_f32x4_add(wasm_f32x4_add(tl, tr), wasm_f32x4_add(bl, br));
            v128_t blur = wasm_f32x4_mul(wasm_f32x4_add(card, wasm_f32x4_mul(diag, v2)), vinv12);

            size_t idx = (size_t)(dy * dst_larger->width + dx) * 4u;
            v128_t prev = wasm_v128_load(&dst_larger->rgba[idx]);
            v128_t out = wasm_f32x4_add(wasm_f32x4_mul(prev, voneminus), wasm_f32x4_mul(blur, vscat));
            wasm_v128_store(&dst_larger->rgba[idx], out);
        }
    }
}

/* Bayer 4x4 signed dither matrix in [-8..7] (exercises sign-extension when widened to int32) */
static const int8_t BAYER_SIGNED[16] = {
    -8,  0, -6,  2,
     4, -4,  6, -2,
    -5,  3, -7,  1,
     7, -1,  5, -3
};

/*
 * Composite bloom onto HDR base, apply Narkowicz ACES filmic tonemap + sRGB gamma,
 * and apply signed Bayer dither before saturating RGBA8 quantization.
 */
void kawase_composite_tonemap(
    const BloomMip *hdr_base,
    const BloomMip *bloom_mip0,
    uint8_t *out_rgba8,
    float bloom_intensity,
    float exposure,
    int32_t frame_idx
) {
    const int32_t w = hdr_base->width;
    const int32_t h = hdr_base->height;
    const v128_t v_int = wasm_f32x4_splat(bloom_intensity);
    const v128_t v_exp = wasm_f32x4_splat(exposure);
    const v128_t va = wasm_f32x4_splat(2.51f);
    const v128_t vb = wasm_f32x4_splat(0.03f);
    const v128_t vc = wasm_f32x4_splat(2.43f);
    const v128_t vd = wasm_f32x4_splat(0.59f);
    const v128_t ve = wasm_f32x4_splat(0.14f);
    const v128_t vzero = wasm_f32x4_splat(0.0f);
    const v128_t vone = wasm_f32x4_splat(1.0f);
    const v128_t v255 = wasm_f32x4_splat(255.0f);

    for (int32_t y = 0; y < h; y++) {
        float v = ((float)y + 0.5f) / (float)h;
        for (int32_t x = 0; x < w; x++) {
            float u = ((float)x + 0.5f) / (float)w;
            size_t idx = (size_t)(y * w + x) * 4u;

            v128_t hdr = wasm_v128_load(&hdr_base->rgba[idx]);
            v128_t bloom = sample_bilinear(bloom_mip0, u, v);
            v128_t xcol = wasm_f32x4_mul(wasm_f32x4_add(hdr, wasm_f32x4_mul(bloom, v_int)), v_exp);

            /* ACES filmic curve */
            v128_t num = wasm_f32x4_mul(xcol, wasm_f32x4_add(wasm_f32x4_mul(va, xcol), vb));
            v128_t den = wasm_f32x4_add(wasm_f32x4_mul(xcol, wasm_f32x4_add(wasm_f32x4_mul(vc, xcol), vd)), ve);
            v128_t mapped = wasm_f32x4_min(wasm_f32x4_max(wasm_f32x4_div(num, den), vzero), vone);

            /* Fast gamma ~1/2.0 via sqrt */
            v128_t srgb = wasm_f32x4_sqrt(mapped);

            /* Signed int8 Bayer dither (sign-extended int8 -> int32) */
            int32_t d_i8 = (int32_t)BAYER_SIGNED[((y & 3) << 2) | ((x + frame_idx) & 3)];
            v128_t dither = wasm_f32x4_splat((float)d_i8 * (0.5f / 16.0f));
            v128_t scaled = wasm_f32x4_add(wasm_f32x4_mul(srgb, v255), dither);
            scaled = wasm_f32x4_min(wasm_f32x4_max(scaled, vzero), v255);

            v128_t qi = wasm_i32x4_trunc_sat_f32x4(scaled);
            out_rgba8[idx + 0] = (uint8_t)wasm_i32x4_extract_lane(qi, 0);
            out_rgba8[idx + 1] = (uint8_t)wasm_i32x4_extract_lane(qi, 1);
            out_rgba8[idx + 2] = (uint8_t)wasm_i32x4_extract_lane(qi, 2);
            out_rgba8[idx + 3] = 255u;
        }
    }
}
