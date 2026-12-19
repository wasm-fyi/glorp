#include "blitter.hpp"

void Canvas::clear(uint32_t rgba) {
    const int32_t total = width * height;
    for (int32_t i = 0; i < total; ++i) {
        pixels[i] = rgba;
    }
}

int32_t measure_text_width(const BdfFont &font, const char *text) {
    int32_t pen_x = 0;
    uint16_t prev_cp = 0;
    for (const char *p = text; *p; ++p) {
        uint16_t cp = static_cast<uint8_t>(*p);
        if (prev_cp) {
            pen_x += font.lookup_kern(prev_cp, cp);
        }
        const BdfGlyphMetrics *g = font.find_glyph(cp);
        if (!g) g = font.find_glyph(' ');
        if (g) pen_x += g->dwidth_x;
        prev_cp = cp;
    }
    return pen_x;
}

static void blit_glyph_clipped(
    Canvas &canvas,
    const BdfFont &font,
    const BdfGlyphMetrics *g,
    int32_t pen_x,
    int32_t baseline_y,
    const ClipRect &clip,
    uint32_t fg_rgba,
    uint32_t &lit_pixels,
    uint32_t &clipped_pixels)
{
    // BDF coordinate convention: BBX bottom-left is at (pen_x + xoff, baseline_y - yoff)
    // Top-left in Y-down framebuffer is (pen_x + xoff, baseline_y - yoff - height).
    const int32_t dst_x0 = pen_x + g->xoff;
    const int32_t dst_y0 = baseline_y - g->yoff - static_cast<int32_t>(g->height);
    const int32_t dst_x1 = dst_x0 + static_cast<int32_t>(g->width);
    const int32_t dst_y1 = dst_y0 + static_cast<int32_t>(g->height);

    const int32_t cx0 = clip.x0 > 0 ? clip.x0 : 0;
    const int32_t cy0 = clip.y0 > 0 ? clip.y0 : 0;
    const int32_t cx1 = clip.x1 < canvas.width ? clip.x1 : canvas.width;
    const int32_t cy1 = clip.y1 < canvas.height ? clip.y1 : canvas.height;

    const int32_t rx0 = dst_x0 > cx0 ? dst_x0 : cx0;
    const int32_t ry0 = dst_y0 > cy0 ? dst_y0 : cy0;
    const int32_t rx1 = dst_x1 < cx1 ? dst_x1 : cx1;
    const int32_t ry1 = dst_y1 < cy1 ? dst_y1 : cy1;

    for (int32_t gy = 0; gy < static_cast<int32_t>(g->height); ++gy) {
        const int32_t sy = dst_y0 + gy;
        const bool y_in = (sy >= ry0 && sy < ry1);
        for (int32_t gx = 0; gx < static_cast<int32_t>(g->width); ++gx) {
            if (!font.sample_atlas_bit(g, gx, gy)) continue;
            const int32_t sx = dst_x0 + gx;
            if (y_in && sx >= rx0 && sx < rx1) {
                canvas.pixels[sy * canvas.width + sx] = fg_rgba;
                ++lit_pixels;
            } else {
                ++clipped_pixels;
            }
        }
    }
}

LayoutResult blit_text_wrapped(
    Canvas &canvas,
    const BdfFont &font,
    const char *text,
    int32_t start_x,
    int32_t start_baseline_y,
    int32_t line_height,
    const ClipRect &clip,
    uint32_t fg_rgba)
{
    LayoutResult res{start_x, start_baseline_y, 0, 0, 1};
    int32_t pen_x = start_x;
    int32_t baseline_y = start_baseline_y;
    uint16_t prev_cp = 0;

    for (const char *p = text; *p; ++p) {
        char ch = *p;
        if (ch == '\n') {
            pen_x = start_x;
            baseline_y += line_height;
            prev_cp = 0;
            ++res.lines;
            continue;
        }
        uint16_t cp = static_cast<uint8_t>(ch);
        if (prev_cp) {
            pen_x += font.lookup_kern(prev_cp, cp);
        }
        const BdfGlyphMetrics *g = font.find_glyph(cp);
        if (!g) g = font.find_glyph(' ');
        if (!g) continue;

        // Word-wrap check at spaces or before glyph overflows clip.x1
        if (ch != ' ' && pen_x > start_x && pen_x + g->dwidth_x > clip.x1) {
            pen_x = start_x;
            baseline_y += line_height;
            ++res.lines;
            prev_cp = 0;
        }

        blit_glyph_clipped(canvas, font, g, pen_x, baseline_y, clip, fg_rgba,
                           res.lit_pixels, res.clipped_pixels);
        pen_x += g->dwidth_x;
        prev_cp = cp;
    }

    res.end_x = pen_x;
    res.end_baseline_y = baseline_y;
    return res;
}
