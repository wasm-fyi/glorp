#pragma once
#include "ass_parser.hpp"
#include <stdint.h>

namespace ass {

// Bezier edge-table entry for scanline anti-aliased rasterization
struct Edge {
    int32_t y_top;    // sub-pixel y * SUB_Y
    int32_t y_bot;    // sub-pixel y * SUB_Y
    float x;          // x at y_top
    float dx_dy;      // dx per sub-scanline
    int8_t dir;       // +1 or -1 winding
    int32_t next;     // linked bucket index in edge-table
};

// Coverage RLE span buffer entry
struct RleSpan {
    int16_t x0;
    int16_t x1;       // exclusive [x0, x1)
    uint8_t cov;      // 0..255
};

struct RleRow {
    int32_t offset;
    int32_t count;
};

struct RleImage {
    int32_t width;
    int32_t height;
    RleRow* rows;
    RleSpan* spans;
    int32_t span_count;
    int32_t span_cap;

    void init(int32_t w, int32_t h);
    void clear();
    void push_span(int32_t y, int16_t x0, int16_t x1, uint8_t cov);
};

// Build Bezier edge-table (flattening cubics adaptively) and rasterize into Coverage RLE Span Buffer
void rasterize_path_to_rle(const Path& path, int32_t width, int32_t height, RleImage* out);

// Generate stroked/dilated outline RLE coverage from base path + border_w (ASS outline)
void rasterize_stroked_to_rle(const Path& path, float border_w, int32_t width, int32_t height, RleImage* out);

// Offset & separable blur RLE coverage for ASS drop shadow (\shad + \blur)
void blur_offset_rle(const RleImage& src, int32_t dx, int32_t dy, int32_t blur_radius, RleImage* out);

// Intersect (or subtract if inverse) coverage RLE spans against clip mask RLE
void apply_clip_mask_rle(const RleImage& src, const RleImage& mask, bool inverse, RleImage* out);

} // namespace ass
