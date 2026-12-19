#include "simd_pixel.hpp"
#include <wasm_simd128.h>

void synthesize_bgra_frame(uint32_t scene_id, uint8_t* bgra, int w, int h) {
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            size_t idx = (static_cast<size_t>(y) * static_cast<size_t>(w) + static_cast<size_t>(x)) * 4u;
            uint8_t r = 0, g = 0, b = 0, a = 255;

            if (scene_id == 0) {
                // UI sprite sheet: flat solid runs, soft alpha-feathered circles, smooth gradients
                if (x >= 12 && x < 52 && y >= 12 && y < 52) {
                    r = 40; g = 140; b = 240; a = 255;
                } else if (x >= 68 && x < 116 && y >= 16 && y < 64) {
                    int dx = x - 92;
                    int dy = y - 40;
                    int d2 = dx * dx + dy * dy;
                    r = 250; g = 110; b = 60;
                    a = (d2 <= 400) ? 255 : ((d2 <= 576) ? static_cast<uint8_t>((576 - d2) * 255 / 176) : 0);
                } else if (y >= 76 && y < 116) {
                    // Subtle +/-1, +/-2 QOI_OP_DIFF & LUMA ramps
                    r = static_cast<uint8_t>(64 + ((x * 2) & 127));
                    g = static_cast<uint8_t>(96 + ((x + y) & 63));
                    b = static_cast<uint8_t>(180 - ((x >> 1) & 63));
                    a = static_cast<uint8_t>(128 + ((y - 76) * 3));
                } else {
                    r = 24; g = 28; b = 36; a = 220;
                }
            } else {
                // Multi-layer overlapping alpha icons + repeating indexed palette
                uint32_t tile = ((static_cast<uint32_t>(x) >> 4) ^ (static_cast<uint32_t>(y) >> 4)) & 3u;
                static const uint8_t pal[4][4] = {
                    { 220, 60, 80, 240 },
                    { 60, 200, 120, 200 },
                    { 80, 120, 235, 160 },
                    { 240, 210, 70, 255 }
                };
                r = pal[tile][0];
                g = pal[tile][1];
                b = pal[tile][2];
                a = pal[tile][3];

                int dx = x - 64;
                int dy = y - 64;
                int r2 = dx * dx + dy * dy;
                if (r2 < 900) {
                    r = static_cast<uint8_t>((r + x) & 255);
                    g = static_cast<uint8_t>((g + y) & 255);
                    a = static_cast<uint8_t>(255 - (r2 >> 2));
                }
            }

            // Write in BGRA memory layout
            bgra[idx + 0] = b;
            bgra[idx + 1] = g;
            bgra[idx + 2] = r;
            bgra[idx + 3] = a;
        }
    }
}

void simd_bgra_to_rgba_premul(const uint8_t* bgra, uint8_t* rgba_out, size_t n_pixels) {
    const v128_t c_128 = wasm_u16x8_splat(128);
    const v128_t alpha_mask = wasm_u8x16_const(
        0x00, 0x00, 0x00, 0xFF,
        0x00, 0x00, 0x00, 0xFF,
        0x00, 0x00, 0x00, 0xFF,
        0x00, 0x00, 0x00, 0xFF
    );

    size_t i = 0;
    for (; i + 4 <= n_pixels; i += 4) {
        v128_t v = wasm_v128_load(bgra + i * 4);
        // Swizzle BGRA -> RGBA in one SIMD shuffle
        v128_t rgba = wasm_i8x16_shuffle(
            v, v,
            2, 1, 0, 3,
            6, 5, 4, 7,
            10, 9, 8, 11,
            14, 13, 12, 15
        );

        // Widen low 2 pixels (8 bytes -> 8 u16) and high 2 pixels
        v128_t lo = wasm_u16x8_extend_low_u8x16(rgba);
        v128_t hi = wasm_u16x8_extend_high_u8x16(rgba);

        // Broadcast alpha lane (3 and 7) across R, G, B, A of each pixel
        v128_t a_lo = wasm_i16x8_shuffle(lo, lo, 3, 3, 3, 3, 7, 7, 7, 7);
        v128_t a_hi = wasm_i16x8_shuffle(hi, hi, 3, 3, 3, 3, 7, 7, 7, 7);

        // Exact div255 for u8*u8: t = rgb * a + 128; out = (t + (t >> 8)) >> 8
        v128_t p_lo = wasm_i16x8_add(wasm_i16x8_mul(lo, a_lo), c_128);
        v128_t p_hi = wasm_i16x8_add(wasm_i16x8_mul(hi, a_hi), c_128);

        v128_t q_lo = wasm_u16x8_shr(wasm_i16x8_add(p_lo, wasm_u16x8_shr(p_lo, 8)), 8);
        v128_t q_hi = wasm_u16x8_shr(wasm_i16x8_add(p_hi, wasm_u16x8_shr(p_hi, 8)), 8);

        v128_t premul = wasm_u8x16_narrow_i16x8(q_lo, q_hi);
        // Keep original alpha byte in lane 3, 7, 11, 15
        v128_t final_px = wasm_v128_bitselect(rgba, premul, alpha_mask);
        wasm_v128_store(rgba_out + i * 4, final_px);
    }

    for (; i < n_pixels; ++i) {
        uint16_t b = bgra[i * 4 + 0];
        uint16_t g = bgra[i * 4 + 1];
        uint16_t r = bgra[i * 4 + 2];
        uint16_t a = bgra[i * 4 + 3];
        uint16_t tr = r * a + 128u;
        uint16_t tg = g * a + 128u;
        uint16_t tb = b * a + 128u;
        rgba_out[i * 4 + 0] = static_cast<uint8_t>((tr + (tr >> 8)) >> 8);
        rgba_out[i * 4 + 1] = static_cast<uint8_t>((tg + (tg >> 8)) >> 8);
        rgba_out[i * 4 + 2] = static_cast<uint8_t>((tb + (tb >> 8)) >> 8);
        rgba_out[i * 4 + 3] = static_cast<uint8_t>(a);
    }
}

void simd_rgba_to_bgra(const uint8_t* rgba, uint8_t* bgra_out, size_t n_pixels) {
    size_t i = 0;
    for (; i + 4 <= n_pixels; i += 4) {
        v128_t v = wasm_v128_load(rgba + i * 4);
        v128_t bgra = wasm_i8x16_shuffle(
            v, v,
            2, 1, 0, 3,
            6, 5, 4, 7,
            10, 9, 8, 11,
            14, 13, 12, 15
        );
        wasm_v128_store(bgra_out + i * 4, bgra);
    }
    for (; i < n_pixels; ++i) {
        bgra_out[i * 4 + 0] = rgba[i * 4 + 2];
        bgra_out[i * 4 + 1] = rgba[i * 4 + 1];
        bgra_out[i * 4 + 2] = rgba[i * 4 + 0];
        bgra_out[i * 4 + 3] = rgba[i * 4 + 3];
    }
}

static inline uint32_t load_u32_le(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

static inline void write_u32_be(uint8_t* p, uint32_t v) {
    p[0] = static_cast<uint8_t>((v >> 24) & 0xFFu);
    p[1] = static_cast<uint8_t>((v >> 16) & 0xFFu);
    p[2] = static_cast<uint8_t>((v >> 8) & 0xFFu);
    p[3] = static_cast<uint8_t>(v & 0xFFu);
}

size_t simd_qoi_encode(const uint8_t* rgba, int w, int h, uint8_t* out_bytes) {
    // 14-byte QOI header
    out_bytes[0] = 'q';
    out_bytes[1] = 'o';
    out_bytes[2] = 'i';
    out_bytes[3] = 'f';
    write_u32_be(out_bytes + 4, static_cast<uint32_t>(w));
    write_u32_be(out_bytes + 8, static_cast<uint32_t>(h));
    out_bytes[12] = 4; // RGBA
    out_bytes[13] = 0; // sRGB with linear alpha

    size_t pos = 14;
    uint32_t index[64];
    for (int k = 0; k < 64; ++k) index[k] = 0;

    uint8_t pr = 0, pg = 0, pb = 0, pa = 255;
    uint32_t prev_u32 = 0xFF000000u; // {r:0, g:0, b:0, a:255} in LE
    int run = 0;

    const size_t n_pixels = static_cast<size_t>(w) * static_cast<size_t>(h);
    const v128_t v_bias2 = wasm_i8x16_splat(2);
    const v128_t v_u4max = wasm_u8x16_splat(3);
    const v128_t v_da_mask = wasm_u8x16_const(
        0, 0, 0, 0xFF, 0, 0, 0, 0xFF, 0, 0, 0, 0xFF, 0, 0, 0, 0xFF
    );

    size_t i = 0;
    while (i < n_pixels) {
        // Fast SIMD128 4-pixel batch inspection for RUN and DIFF candidates
        if (i + 4 <= n_pixels) {
            v128_t cur4 = wasm_v128_load(rgba + i * 4);
            // Build prev4 = [prev_u32, px0, px1, px2]
            v128_t prev_splat = wasm_u32x4_splat(prev_u32);
            v128_t prev4 = wasm_i8x16_shuffle(
                prev_splat, cur4,
                0, 1, 2, 3,
                16, 17, 18, 19,
                20, 21, 22, 23,
                24, 25, 26, 27
            );

            // Check 4-pixel equality mask (for QOI_OP_RUN)
            v128_t eq4 = wasm_i32x4_eq(cur4, prev4);
            int eq_bits = wasm_i32x4_bitmask(eq4);

            // Check 4-pixel DIFF eligibility: (diff + 2) <= 3 (unsigned) for RGB and da == 0
            v128_t diff4 = wasm_i8x16_sub(cur4, prev4);
            v128_t biased = wasm_i8x16_add(diff4, v_bias2);
            // If da == 0, biased[3] == 2 <= 3; for RGB in [-2..1], biased <= 3.
            // Also check da == 0 strictly: (diff4 & v_da_mask) == 0.
            v128_t le3 = wasm_u8x16_le(biased, v_u4max);
            v128_t da_zero = wasm_i8x16_eq(wasm_v128_and(diff4, v_da_mask), wasm_i8x16_splat(0));
            v128_t diff_ok_bytes = wasm_v128_and(le3, wasm_v128_or(da_zero, wasm_v128_not(v_da_mask)));
            int diff_bits = wasm_i32x4_bitmask(wasm_i32x4_eq(diff_ok_bytes, wasm_i8x16_splat(-1)));

            if (eq_bits == 0xF && run + 4 <= 62) {
                // Entire 4-pixel batch is identical to prev_u32!
                run += 4;
                if (run == 62 || i + 4 == n_pixels) {
                    out_bytes[pos++] = static_cast<uint8_t>(0xC0u | (run - 1));
                    run = 0;
                }
                i += 4;
                continue;
            }

            if (eq_bits == 0 && diff_bits == 0xF && run == 0) {
                // All 4 pixels can be emitted directly via QOI_OP_DIFF (updating index table)!
                for (int lane = 0; lane < 4; ++lane) {
                    const uint8_t* p = rgba + (i + static_cast<size_t>(lane)) * 4;
                    uint8_t r = p[0], g = p[1], b = p[2], a = p[3];
                    uint32_t px_u32 = load_u32_le(p);
                    int idx_pos = (r * 3 + g * 5 + b * 7 + a * 11) & 63;
                    if (index[idx_pos] == px_u32) {
                        out_bytes[pos++] = static_cast<uint8_t>(idx_pos);
                    } else {
                        index[idx_pos] = px_u32;
                        int8_t vr = static_cast<int8_t>(r - pr);
                        int8_t vg = static_cast<int8_t>(g - pg);
                        int8_t vb = static_cast<int8_t>(b - pb);
                        out_bytes[pos++] = static_cast<uint8_t>(
                            0x40 | ((vr + 2) << 4) | ((vg + 2) << 2) | (vb + 2)
                        );
                    }
                    pr = r; pg = g; pb = b; pa = a;
                    prev_u32 = px_u32;
                }
                i += 4;
                continue;
            }
        }

        // Scalar QOI fallback for single pixel (handles RUN flush, INDEX, LUMA, RGB, RGBA)
        const uint8_t* p = rgba + i * 4;
        uint8_t r = p[0], g = p[1], b = p[2], a = p[3];
        uint32_t px_u32 = load_u32_le(p);

        if (px_u32 == prev_u32) {
            run++;
            if (run == 62 || i + 1 == n_pixels) {
                out_bytes[pos++] = static_cast<uint8_t>(0xC0u | (run - 1));
                run = 0;
            }
        } else {
            if (run > 0) {
                out_bytes[pos++] = static_cast<uint8_t>(0xC0u | (run - 1));
                run = 0;
            }

            int idx_pos = (r * 3 + g * 5 + b * 7 + a * 11) & 63;
            if (index[idx_pos] == px_u32) {
                out_bytes[pos++] = static_cast<uint8_t>(idx_pos);
            } else {
                index[idx_pos] = px_u32;

                if (a == pa) {
                    int8_t vr = static_cast<int8_t>(r - pr);
                    int8_t vg = static_cast<int8_t>(g - pg);
                    int8_t vb = static_cast<int8_t>(b - pb);
                    int8_t vg_r = static_cast<int8_t>(vr - vg);
                    int8_t vg_b = static_cast<int8_t>(vb - vg);

                    if (vr > -3 && vr < 2 && vg > -3 && vg < 2 && vb > -3 && vb < 2) {
                        out_bytes[pos++] = static_cast<uint8_t>(
                            0x40 | ((vr + 2) << 4) | ((vg + 2) << 2) | (vb + 2)
                        );
                    } else if (vg_r > -9 && vg_r < 8 && vg > -33 && vg < 32 && vg_b > -9 && vg_b < 8) {
                        out_bytes[pos++] = static_cast<uint8_t>(0x80 | (vg + 32));
                        out_bytes[pos++] = static_cast<uint8_t>(((vg_r + 8) << 4) | (vg_b + 8));
                    } else {
                        out_bytes[pos++] = 0xFE;
                        out_bytes[pos++] = r;
                        out_bytes[pos++] = g;
                        out_bytes[pos++] = b;
                    }
                } else {
                    out_bytes[pos++] = 0xFF;
                    out_bytes[pos++] = r;
                    out_bytes[pos++] = g;
                    out_bytes[pos++] = b;
                    out_bytes[pos++] = a;
                }
            }
            pr = r; pg = g; pb = b; pa = a;
            prev_u32 = px_u32;
        }
        i++;
    }

    // 8-byte QOI end marker
    for (int k = 0; k < 7; ++k) out_bytes[pos++] = 0x00;
    out_bytes[pos++] = 0x01;
    return pos;
}
