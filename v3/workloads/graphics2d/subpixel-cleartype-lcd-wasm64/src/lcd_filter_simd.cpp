#include "lcd_filter_simd.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <math.h>

void lcd_canvas_init(LcdCanvas* c, int32_t w, int32_t h, uint8_t r, uint8_t g, uint8_t b) {
    c->width = w;
    c->height = h;
    c->rgba = (uint8_t*)glorp_malloc((size_t)(w * h * 4));
    for (int32_t i = 0; i < w * h; i++) {
        c->rgba[i * 4 + 0] = r;
        c->rgba[i * 4 + 1] = g;
        c->rgba[i * 4 + 2] = b;
        c->rgba[i * 4 + 3] = 255;
    }
    for (int i = 0; i < 256; i++) {
        float u = (float)i / 255.0f;
        c->srgb_to_lin[i] = powf(u, 1.8f); // ClearType perceptual gamma ~1.8
    }
    for (int i = 0; i <= 1024; i++) {
        float u = (float)i / 1024.0f;
        float s = powf(u, 1.0f / 1.8f) * 255.0f + 0.5f;
        c->lin_to_srgb[i] = s > 255.0f ? 255 : (uint8_t)s;
    }
}

// 5-tap color-balanced energy-preserving ClearType/FreeType LCD FIR filter:
// Weights = [8, 77, 86, 77, 8] (sum = 256), applied across 3x subpixel row via SIMD128
void lcd_fir5_filter_row_simd(const uint8_t* in_sub, uint8_t* out_sub, int32_t sub_w) {
    const v128_t w0 = wasm_i16x8_splat(8);
    const v128_t w1 = wasm_i16x8_splat(77);
    const v128_t w2 = wasm_i16x8_splat(86);
    const v128_t c128 = wasm_i16x8_splat(128);

    int32_t x = 2;
    for (; x + 8 <= sub_w - 2; x += 8) {
        v128_t s_m2 = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(in_sub + x - 2));
        v128_t s_m1 = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(in_sub + x - 1));
        v128_t s_0  = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(in_sub + x));
        v128_t s_p1 = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(in_sub + x + 1));
        v128_t s_p2 = wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(in_sub + x + 2));

        v128_t outer = wasm_i16x8_mul(wasm_i16x8_add(s_m2, s_p2), w0);
        v128_t inner = wasm_i16x8_mul(wasm_i16x8_add(s_m1, s_p1), w1);
        v128_t center = wasm_i16x8_mul(s_0, w2);

        v128_t acc = wasm_i16x8_add(wasm_i16x8_add(outer, inner), wasm_i16x8_add(center, c128));
        v128_t res16 = wasm_u16x8_shr(acc, 8);
        v128_t packed = wasm_u8x16_narrow_i16x8(res16, res16);
        wasm_v128_store64_lane(out_sub + x, packed, 0);
    }

    for (int32_t i = 0; i < sub_w; i++) {
        if (i >= 2 && i < x) continue;
        int32_t v0 = (i >= 2) ? in_sub[i - 2] : 0;
        int32_t v1 = (i >= 1) ? in_sub[i - 1] : 0;
        int32_t v2 = in_sub[i];
        int32_t v3 = (i + 1 < sub_w) ? in_sub[i + 1] : 0;
        int32_t v4 = (i + 2 < sub_w) ? in_sub[i + 2] : 0;
        int32_t sum = 8 * (v0 + v4) + 77 * (v1 + v3) + 86 * v2 + 128;
        int32_t val = sum >> 8;
        out_sub[i] = val > 255 ? 255 : (uint8_t)val;
    }
}

void lcd_composite_glyph(LcdCanvas* c, const SubpixelGlyphMap& gm, uint8_t fg_r, uint8_t fg_g, uint8_t fg_b) {
    if (!gm.sub_cov || gm.sub_w <= 0) return;

    uint8_t* filtered = (uint8_t*)glorp_malloc((size_t)gm.sub_w);
    const float fr_lin = c->srgb_to_lin[fg_r];
    const float fg_lin = c->srgb_to_lin[fg_g];
    const float fb_lin = c->srgb_to_lin[fg_b];

    for (int32_t row = 0; row < gm.pixel_h; row++) {
        int32_t dy = gm.y0 + row;
        if (dy < 0 || dy >= c->height) continue;

        lcd_fir5_filter_row_simd(gm.sub_cov + row * gm.sub_w, filtered, gm.sub_w);

        uint8_t* dst_row = c->rgba + dy * c->width * 4;
        for (int32_t col = 0; col < gm.pixel_w; col++) {
            int32_t dx = gm.x0 + col;
            if (dx < 0 || dx >= c->width) continue;

            uint8_t ar = filtered[col * 3 + 0];
            uint8_t ag = filtered[col * 3 + 1];
            uint8_t ab = filtered[col * 3 + 2];
            if ((ar | ag | ab) == 0) continue;

            uint8_t* px = dst_row + dx * 4;
            float a_r = (float)ar * (1.0f / 255.0f);
            float a_g = (float)ag * (1.0f / 255.0f);
            float a_b = (float)ab * (1.0f / 255.0f);

            float out_r = fr_lin * a_r + c->srgb_to_lin[px[0]] * (1.0f - a_r);
            float out_g = fg_lin * a_g + c->srgb_to_lin[px[1]] * (1.0f - a_g);
            float out_b = fb_lin * a_b + c->srgb_to_lin[px[2]] * (1.0f - a_b);

            int ir = (int)(out_r * 1024.0f + 0.5f);
            int ig = (int)(out_g * 1024.0f + 0.5f);
            int ib = (int)(out_b * 1024.0f + 0.5f);
            px[0] = c->lin_to_srgb[ir < 0 ? 0 : (ir > 1024 ? 1024 : ir)];
            px[1] = c->lin_to_srgb[ig < 0 ? 0 : (ig > 1024 ? 1024 : ig)];
            px[2] = c->lin_to_srgb[ib < 0 ? 0 : (ib > 1024 ? 1024 : ib)];
        }
    }

    glorp_free(filtered);
}
