#include "slug.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float clamp01(float v) {
    if (v < 0.0f) return 0.0f;
    if (v > 1.0f) return 1.0f;
    return v;
}

// Lengyel Slug root-eligibility lookup code from (y0 > 0, y1 > 0, y2 > 0)
static inline uint32_t calc_root_code(float y0, float y1, float y2) {
    uint32_t i0 = (y0 > 0.0f) ? 1u : 0u;
    uint32_t i1 = (y1 > 0.0f) ? 2u : 0u;
    uint32_t i2 = (y2 > 0.0f) ? 4u : 0u;
    uint32_t shift = i0 | i1 | i2;
    return (0x2E74u >> (shift * 2u)) & 0x3u;
}

static float solve_horiz_curve(const SlugQuad *q, float px, float py, float ppem) {
    float x0 = q->x0 - px, y0 = q->y0 - py;
    float x1 = q->x1 - px, y1 = q->y1 - py;
    float x2 = q->x2 - px, y2 = q->y2 - py;

    uint32_t code = calc_root_code(y0, y1, y2);
    if (code == 0u) return 0.0f;

    float a = y0 - 2.0f * y1 + y2;
    float b = y0 - y1;
    float c = y0;

    float t0 = 0.0f, t1 = 0.0f;
    if (fabsf(a) < 1e-5f) {
        // Degenerate linear segment: 2*b*t = c
        if (fabsf(b) < 1e-6f) return 0.0f;
        t0 = c / (2.0f * b);
        t1 = t0;
    } else {
        float d = b * b - a * c;
        if (d < 0.0f) d = 0.0f;
        float sd = sqrtf(d);
        t0 = (b - sd) / a;
        t1 = (b + sd) / a;
    }

    float cov = 0.0f;
    if (code & 1u) {
        float omt = 1.0f - t0;
        float rx = omt * omt * x0 + 2.0f * omt * t0 * x1 + t0 * t0 * x2;
        cov += clamp01(rx * ppem + 0.5f);
    }
    if (code & 2u) {
        float omt = 1.0f - t1;
        float rx = omt * omt * x0 + 2.0f * omt * t1 * x1 + t1 * t1 * x2;
        cov -= clamp01(rx * ppem + 0.5f);
    }
    return cov;
}

static float solve_vert_curve(const SlugQuad *q, float px, float py, float ppem) {
    float x0 = q->x0 - px, y0 = q->y0 - py;
    float x1 = q->x1 - px, y1 = q->y1 - py;
    float x2 = q->x2 - px, y2 = q->y2 - py;

    uint32_t code = calc_root_code(x0, x1, x2);
    if (code == 0u) return 0.0f;

    float a = x0 - 2.0f * x1 + x2;
    float b = x0 - x1;
    float c = x0;

    float t0 = 0.0f, t1 = 0.0f;
    if (fabsf(a) < 1e-5f) {
        if (fabsf(b) < 1e-6f) return 0.0f;
        t0 = c / (2.0f * b);
        t1 = t0;
    } else {
        float d = b * b - a * c;
        if (d < 0.0f) d = 0.0f;
        float sd = sqrtf(d);
        t0 = (b - sd) / a;
        t1 = (b + sd) / a;
    }

    float cov = 0.0f;
    if (code & 1u) {
        float omt = 1.0f - t0;
        float ry = omt * omt * y0 + 2.0f * omt * t0 * y1 + t0 * t0 * y2;
        cov -= clamp01(ry * ppem + 0.5f);
    }
    if (code & 2u) {
        float omt = 1.0f - t1;
        float ry = omt * omt * y0 + 2.0f * omt * t1 * y1 + t1 * t1 * y2;
        cov += clamp01(ry * ppem + 0.5f);
    }
    return cov;
}

// Tail-recursive Wasm 3.0 `return_call` band curve walker for horizontal bands
static float walk_hband_tail(
    const SlugGlyph *g,
    const SlugBandList *band,
    int i,
    float px,
    float py,
    float ppem,
    float acc
) {
    if (i >= band->count) return acc;
    const SlugQuad *q = &g->curves[band->indices[i]];
    // Early out: curves are sorted descending by max_x
    if (q->max_x * ppem + 0.5f < px * ppem) {
        return acc;
    }
    float next_acc = acc + solve_horiz_curve(q, px, py, ppem);
    __attribute__((musttail)) return walk_hband_tail(g, band, i + 1, px, py, ppem, next_acc);
}

// Tail-recursive Wasm 3.0 `return_call` band curve walker for vertical bands
static float walk_vband_tail(
    const SlugGlyph *g,
    const SlugBandList *band,
    int i,
    float px,
    float py,
    float ppem,
    float acc
) {
    if (i >= band->count) return acc;
    const SlugQuad *q = &g->curves[band->indices[i]];
    if (q->max_y * ppem + 0.5f < py * ppem) {
        return acc;
    }
    float next_acc = acc + solve_vert_curve(q, px, py, ppem);
    __attribute__((musttail)) return walk_vband_tail(g, band, i + 1, px, py, ppem, next_acc);
}

float slug_eval_pixel_coverage(
    const SlugGlyph *g,
    const SlugBandIndex *idx,
    float gx,
    float gy,
    float pixels_per_em
) {
    if (gx < g->bbox_min_x - 1.0f / pixels_per_em || gx > g->bbox_max_x + 1.0f / pixels_per_em ||
        gy < g->bbox_min_y - 1.0f / pixels_per_em || gy > g->bbox_max_y + 1.0f / pixels_per_em) {
        return 0.0f;
    }

    int hb = (int)(gy * idx->band_scale_y + idx->band_offset_y);
    if (hb < 0) hb = 0;
    if (hb >= SLUG_NUM_BANDS) hb = SLUG_NUM_BANDS - 1;

    int vb = (int)(gx * idx->band_scale_x + idx->band_offset_x);
    if (vb < 0) vb = 0;
    if (vb >= SLUG_NUM_BANDS) vb = SLUG_NUM_BANDS - 1;

    float cov_x = walk_hband_tail(g, &idx->h_bands[hb], 0, gx, gy, pixels_per_em, 0.0f);
    float cov_y = walk_vband_tail(g, &idx->v_bands[vb], 0, gx, gy, pixels_per_em, 0.0f);

    float ax = clamp01(fabsf(cov_x));
    float ay = clamp01(fabsf(cov_y));
    return 0.5f * (ax + ay);
}

void slug_rasterize_glyph(
    const SlugGlyph *g,
    const SlugBandIndex *idx,
    uint8_t *rgba,
    int atlas_w,
    int dst_x,
    int dst_y,
    int box_size,
    uint8_t r,
    uint8_t gv,
    uint8_t b
) {
    const float ppem = (float)box_size;
    const float inv_ppem = 1.0f / ppem;
    const v128_t v_fg = wasm_f32x4_make((float)r, (float)gv, (float)b, 255.0f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);
    const v128_t v_half = wasm_f32x4_splat(0.5f);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_255 = wasm_f32x4_splat(255.0f);

    for (int py = 0; py < box_size; ++py) {
        const float gy = ((float)py + 0.5f) * inv_ppem;
        const int ay = dst_y + py;
        for (int px = 0; px < box_size; ++px) {
            const float gx = ((float)px + 0.5f) * inv_ppem;
            const float cov = slug_eval_pixel_coverage(g, idx, gx, gy, ppem);
            if (cov <= 0.002f) continue;

            const int off = (ay * atlas_w + (dst_x + px)) * 4;
            const v128_t v_bg = wasm_f32x4_make(
                (float)rgba[off + 0],
                (float)rgba[off + 1],
                (float)rgba[off + 2],
                255.0f
            );
            const v128_t v_cov = wasm_f32x4_splat(cov);
            const v128_t v_inv = wasm_f32x4_sub(v_one, v_cov);
            const v128_t blended = wasm_f32x4_relaxed_madd(v_fg, v_cov, wasm_f32x4_mul(v_bg, v_inv));
            const v128_t clamped = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(blended, v_zero), v_255);
            const v128_t q = wasm_i32x4_relaxed_trunc_f32x4(wasm_f32x4_add(clamped, v_half));

            rgba[off + 0] = (uint8_t)wasm_i32x4_extract_lane(q, 0);
            rgba[off + 1] = (uint8_t)wasm_i32x4_extract_lane(q, 1);
            rgba[off + 2] = (uint8_t)wasm_i32x4_extract_lane(q, 2);
            rgba[off + 3] = 255;
        }
    }
}
