#ifndef SUBPIXEL_RASTER_HPP
#define SUBPIXEL_RASTER_HPP

#include "glyph_outlines.hpp"
#include <stdint.h>

struct SubpixelGlyphMap {
    int32_t x0, y0;
    int32_t pixel_w, pixel_h;
    int32_t sub_w;       // pixel_w * 3
    uint8_t* sub_cov;    // pixel_h * sub_w bytes (0..255 per R/G/B subpixel column)
};

SubpixelGlyphMap rasterize_glyph_3x(
    const FontLibrary* lib,
    uint8_t ch,
    float origin_x,
    float baseline_y,
    float font_px
);

#endif
