#include "subpixel_raster.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

struct Edge {
    float x0, y0;
    float x1, y1;
    int8_t dir;
};

struct EdgeBuf {
    Edge* data;
    uint32_t len;
    uint32_t cap;
};

static void push_edge(EdgeBuf* eb, float x0, float y0, float x1, float y1) {
    if (fabsf(y0 - y1) < 1e-5f) return;
    if (eb->len >= eb->cap) {
        eb->cap *= 2;
        eb->data = (Edge*)glorp_realloc(eb->data, eb->cap * sizeof(Edge));
    }
    if (y0 < y1) {
        eb->data[eb->len++] = Edge{x0, y0, x1, y1, 1};
    } else {
        eb->data[eb->len++] = Edge{x1, y1, x0, y0, -1};
    }
}

static void flatten_quad(EdgeBuf* eb, float x0, float y0, float x1, float y1, float x2, float y2, int depth) {
    if (depth >= 6) {
        push_edge(eb, x0, y0, x2, y2);
        return;
    }
    float mx = 0.25f * (x0 + 2.0f * x1 + x2);
    float my = 0.25f * (y0 + 2.0f * y1 + y2);
    float lx = 0.5f * (x0 + x2);
    float ly = 0.5f * (y0 + y2);
    float dx = mx - lx;
    float dy = my - ly;
    if (dx * dx + dy * dy <= 0.04f) {
        push_edge(eb, x0, y0, x2, y2);
        return;
    }
    float x01 = 0.5f * (x0 + x1);
    float y01 = 0.5f * (y0 + y1);
    float x12 = 0.5f * (x1 + x2);
    float y12 = 0.5f * (y1 + y2);
    flatten_quad(eb, x0, y0, x01, y01, mx, my, depth + 1);
    flatten_quad(eb, mx, my, x12, y12, x2, y2, depth + 1);
}

// Mild stem-hinting grid-fitter on horizontal coordinates for crisp LCD vertical stems
static inline float hint_x_3x(float x_px) {
    return floorf(x_px * 3.0f + 0.5f);
}

SubpixelGlyphMap rasterize_glyph_3x(
    const FontLibrary* lib,
    uint8_t ch,
    float origin_x,
    float baseline_y,
    float font_px
) {
    SubpixelGlyphMap res{};
    if (ch >= 128) return res;
    const GlyphOutline& g = lib->glyphs[ch];
    if (g.cmd_count == 0) return res;

    EdgeBuf eb;
    eb.cap = 256;
    eb.len = 0;
    eb.data = (Edge*)glorp_malloc(eb.cap * sizeof(Edge));

    float sx = 0.0f, sy = 0.0f, cx = 0.0f, cy = 0.0f;
    bool open = false;

    for (uint16_t i = 0; i < g.cmd_count; i++) {
        const OutlineCmd& c = lib->cmds[g.cmd_offset + i];
        float px0 = hint_x_3x(origin_x + c.x0 * font_px);
        float py0 = baseline_y - c.y0 * font_px;
        float px1 = hint_x_3x(origin_x + c.x1 * font_px);
        float py1 = baseline_y - c.y1 * font_px;

        switch (c.kind) {
            case CmdKind::MoveTo:
                if (open) push_edge(&eb, cx, cy, sx, sy);
                sx = cx = px0;
                sy = cy = py0;
                open = true;
                break;
            case CmdKind::LineTo:
                push_edge(&eb, cx, cy, px0, py0);
                cx = px0;
                cy = py0;
                break;
            case CmdKind::QuadTo:
                flatten_quad(&eb, cx, cy, px0, py0, px1, py1, 0);
                cx = px1;
                cy = py1;
                break;
            case CmdKind::Close:
                if (open) {
                    push_edge(&eb, cx, cy, sx, sy);
                    cx = sx;
                    cy = sy;
                    open = false;
                }
                break;
        }
    }
    if (open) push_edge(&eb, cx, cy, sx, sy);
    if (eb.len == 0) {
        glorp_free(eb.data);
        return res;
    }

    float min_x = 1e9f, max_x = -1e9f, min_y = 1e9f, max_y = -1e9f;
    for (uint32_t i = 0; i < eb.len; i++) {
        const Edge& e = eb.data[i];
        if (e.x0 < min_x) min_x = e.x0;
        if (e.x1 < min_x) min_x = e.x1;
        if (e.x0 > max_x) max_x = e.x0;
        if (e.x1 > max_x) max_x = e.x1;
        if (e.y0 < min_y) min_y = e.y0;
        if (e.y1 > max_y) max_y = e.y1;
    }

    // Pad 1 pixel horizontally on each side for the 5-tap LCD FIR filter taps
    int32_t px_x0 = (int32_t)floorf(min_x / 3.0f) - 1;
    int32_t px_x1 = (int32_t)ceilf(max_x / 3.0f) + 1;
    int32_t px_y0 = (int32_t)floorf(min_y);
    int32_t px_y1 = (int32_t)ceilf(max_y);

    res.x0 = px_x0;
    res.y0 = px_y0;
    res.pixel_w = px_x1 - px_x0;
    res.pixel_h = px_y1 - px_y0;
    res.sub_w = res.pixel_w * 3;
    if (res.pixel_w <= 0 || res.pixel_h <= 0) {
        glorp_free(eb.data);
        return SubpixelGlyphMap{};
    }

    res.sub_cov = (uint8_t*)glorp_calloc((size_t)(res.pixel_h * res.sub_w), 1);

    struct Hit { float x; int8_t dir; };
    Hit* hits = (Hit*)glorp_malloc(eb.len * sizeof(Hit));
    const float sub_y_off[4] = {0.125f, 0.375f, 0.625f, 0.875f};
    const float sub_x_origin = (float)(px_x0 * 3);

    for (int32_t row = 0; row < res.pixel_h; row++) {
        uint8_t* dst_row = res.sub_cov + row * res.sub_w;
        for (int s = 0; s < 4; s++) {
            float y = (float)(px_y0 + row) + sub_y_off[s];
            uint32_t nhits = 0;
            for (uint32_t i = 0; i < eb.len; i++) {
                const Edge& e = eb.data[i];
                if (e.y0 <= y && y < e.y1) {
                    float t = (y - e.y0) / (e.y1 - e.y0);
                    hits[nhits++] = Hit{e.x0 + (e.x1 - e.x0) * t - sub_x_origin, e.dir};
                }
            }
            if (nhits < 2) continue;
            // Insertion sort hits by x
            for (uint32_t i = 1; i < nhits; i++) {
                Hit k = hits[i];
                int32_t j = (int32_t)i - 1;
                while (j >= 0 && hits[j].x > k.x) {
                    hits[j + 1] = hits[j];
                    j--;
                }
                hits[j + 1] = k;
            }
            int winding = 0;
            for (uint32_t i = 0; i + 1 < nhits; i++) {
                winding += hits[i].dir;
                if (winding != 0) {
                    float xl = hits[i].x;
                    float xr = hits[i + 1].x;
                    int32_t c0 = (int32_t)floorf(xl);
                    int32_t c1 = (int32_t)ceilf(xr);
                    if (c0 < 0) c0 = 0;
                    if (c1 > res.sub_w) c1 = res.sub_w;
                    for (int32_t col = c0; col < c1; col++) {
                        float cl = (float)col;
                        float cr = cl + 1.0f;
                        float ov = (xr < cr ? xr : cr) - (xl > cl ? xl : cl);
                        if (ov > 0.0f) {
                            uint16_t add = (uint16_t)(ov * 63.75f + 0.5f);
                            uint16_t sum = (uint16_t)dst_row[col] + add;
                            dst_row[col] = sum > 255 ? 255 : (uint8_t)sum;
                        }
                    }
                }
            }
        }
    }

    glorp_free(hits);
    glorp_free(eb.data);
    return res;
}
