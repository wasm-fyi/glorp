#include "spectral.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

namespace km {

namespace {

constexpr int CANVAS_W = 128;
constexpr int CANVAS_H = 128;

// Tail-recursive Wasm 3.0 `return_call` compositor applying overlapping spectral pigment strokes
void apply_stroke_tail(
    const BrushStroke *strokes,
    int idx,
    int count,
    float *pigment_grid,
    int w,
    int h
) {
    if (idx >= count) return;

    const BrushStroke &st = strokes[idx];
    int x0 = static_cast<int>(floorf(st.cx - st.radius - 1.0f));
    int x1 = static_cast<int>(ceilf(st.cx + st.radius + 1.0f));
    int y0 = static_cast<int>(floorf(st.cy - st.radius - 1.0f));
    int y1 = static_cast<int>(ceilf(st.cy + st.radius + 1.0f));
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 >= w) x1 = w - 1;
    if (y1 >= h) y1 = h - 1;

    const float inv_r2 = 1.0f / (st.radius * st.radius);
    const v128_t vw0 = wasm_v128_load(&st.weights[0]);
    const v128_t vw1 = wasm_v128_load(&st.weights[4]);

    for (int y = y0; y <= y1; ++y) {
        const float dy = static_cast<float>(y) + 0.5f - st.cy;
        for (int x = x0; x <= x1; ++x) {
            const float dx = static_cast<float>(x) + 0.5f - st.cx;
            const float d2 = (dx * dx + dy * dy) * inv_r2;
            if (d2 >= 1.0f) continue;

            // Smooth radial bristle falloff
            const float falloff = (1.0f - d2);
            const float a = st.opacity * falloff * falloff;
            const v128_t va = wasm_f32x4_splat(a);
            const v128_t vinv = wasm_f32x4_splat(1.0f - a);

            float *dst = &pigment_grid[(y * w + x) * NUM_PIGMENTS];
            const v128_t d0 = wasm_v128_load(&dst[0]);
            const v128_t d1 = wasm_v128_load(&dst[4]);
            wasm_v128_store(&dst[0], wasm_f32x4_relaxed_madd(vw0, va, wasm_f32x4_mul(d0, vinv)));
            wasm_v128_store(&dst[4], wasm_f32x4_relaxed_madd(vw1, va, wasm_f32x4_mul(d1, vinv)));
        }
    }

    __attribute__((musttail)) return apply_stroke_tail(strokes, idx + 1, count, pigment_grid, w, h);
}

}  // namespace

uint64_t render_spectral_canvas(
    const PigmentKS pigments[NUM_PIGMENTS],
    const Spectrum32 &xw,
    const Spectrum32 &yw,
    const Spectrum32 &zw
) {
    float *grid = static_cast<float *>(glorp_malloc(CANVAS_W * CANVAS_H * NUM_PIGMENTS * sizeof(float)));
    // Initialize paper canvas to Titanium White base coat
    for (int i = 0; i < CANVAS_W * CANVAS_H; ++i) {
        for (int p = 0; p < NUM_PIGMENTS; ++p) {
            grid[i * NUM_PIGMENTS + p] = (p == PIG_TITANIUM_WHITE) ? 1.0f : 0.0f;
        }
    }

    const BrushStroke strokes[8] = {
        // Phthalo Blue wash on left
        {42.0f, 52.0f, 34.0f, 0.85f, {0.85f, 0.0f, 0.15f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f}},
        // Cadmium Yellow wash overlapping center -> physical green blend!
        {78.0f, 52.0f, 34.0f, 0.82f, {0.0f, 0.88f, 0.12f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f}},
        // Quinacridone Magenta + Yellow warm coral lobe
        {64.0f, 88.0f, 30.0f, 0.78f, {0.0f, 0.25f, 0.15f, 0.60f, 0.0f, 0.0f, 0.0f, 0.0f}},
        // Cadmium Red accent
        {92.0f, 92.0f, 22.0f, 0.80f, {0.0f, 0.0f, 0.10f, 0.0f, 0.90f, 0.0f, 0.0f, 0.0f}},
        // Viridian Green highlight
        {32.0f, 92.0f, 24.0f, 0.75f, {0.0f, 0.15f, 0.20f, 0.0f, 0.0f, 0.65f, 0.0f, 0.0f}},
        // Burnt Umber shadow stroke
        {64.0f, 24.0f, 28.0f, 0.55f, {0.0f, 0.0f, 0.10f, 0.0f, 0.0f, 0.0f, 0.90f, 0.0f}},
        // Titanium White highlight dab
        {60.0f, 56.0f, 14.0f, 0.45f, {0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f}},
        // Ivory Black contour stroke
        {104.0f, 32.0f, 16.0f, 0.60f, {0.0f, 0.0f, 0.15f, 0.0f, 0.0f, 0.0f, 0.0f, 0.85f}},
    };

    apply_stroke_tail(strokes, 0, 8, grid, CANVAS_W, CANVAS_H);

    uint8_t *rgba = static_cast<uint8_t *>(glorp_malloc(CANVAS_W * CANVAS_H * 4));
    Spectrum32 base_r, glazed_r;
    uint64_t spec_hash = 0x4B5542454C4B4133ULL;

    for (int y = 0; y < CANVAS_H; ++y) {
        for (int x = 0; x < CANVAS_W; ++x) {
            const int idx = y * CANVAS_W + x;
            const float *w = &grid[idx * NUM_PIGMENTS];
            mix_pigments_km(pigments, w, base_r);

            // Apply subtle translucent Viridian/Quinacridone glaze in diagonal band
            if (x + y > 100 && x + y < 156) {
                const float thickness = 0.25f * (1.0f - fabsf(static_cast<float>(x + y - 128)) / 28.0f);
                glaze_km_layer(pigments[PIG_VIRIDIAN_GREEN], thickness, base_r, glazed_r);
                const Rgb8 px = spectrum_to_srgb8(glazed_r, xw, yw, zw);
                rgba[idx * 4 + 0] = px.r;
                rgba[idx * 4 + 1] = px.g;
                rgba[idx * 4 + 2] = px.b;
                rgba[idx * 4 + 3] = px.a;
            } else {
                const Rgb8 px = spectrum_to_srgb8(base_r, xw, yw, zw);
                rgba[idx * 4 + 0] = px.r;
                rgba[idx * 4 + 1] = px.g;
                rgba[idx * 4 + 2] = px.b;
                rgba[idx * 4 + 3] = px.a;
            }

            if ((idx & 63) == 0) {
                spec_hash = glorp_fnv1a64_bytes(spec_hash, &rgba[idx * 4], 4);
            }
        }
    }

    qoi_desc desc;
    desc.width = CANVAS_W;
    desc.height = CANVAS_H;
    desc.channels = 4;
    desc.colorspace = QOI_SRGB;

    int qoi_len = 0;
    void *qoi_bytes = qoi_encode(rgba, &desc, &qoi_len);
    if (!qoi_bytes || qoi_len <= 0) return 0ULL;

    uint64_t h = XXH64(qoi_bytes, static_cast<size_t>(qoi_len), spec_hash);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(qoi_len));

    glorp_free(qoi_bytes);
    glorp_free(rgba);
    glorp_free(grid);
    return h;
}

}  // namespace km
