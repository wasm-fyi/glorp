#pragma once

#include "bdf_font.hpp"
#include <stdint.h>

struct ClipRect {
    int32_t x0, y0, x1, y1; // half-open [x0, x1) x [y0, y1)
};

struct Canvas {
    int32_t width = 0;
    int32_t height = 0;
    uint32_t *pixels = nullptr;

    void clear(uint32_t rgba);
};

struct LayoutResult {
    int32_t end_x;
    int32_t end_baseline_y;
    uint32_t lit_pixels;
    uint32_t clipped_pixels;
    uint32_t lines;
};

int32_t measure_text_width(const BdfFont &font, const char *text);

LayoutResult blit_text_wrapped(
    Canvas &canvas,
    const BdfFont &font,
    const char *text,
    int32_t start_x,
    int32_t start_baseline_y,
    int32_t line_height,
    const ClipRect &clip,
    uint32_t fg_rgba);
