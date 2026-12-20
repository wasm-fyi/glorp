#ifndef LCD_FILTER_SIMD_HPP
#define LCD_FILTER_SIMD_HPP

#include "subpixel_raster.hpp"
#include <stdint.h>

struct LcdCanvas {
    int32_t width;
    int32_t height;
    uint8_t* rgba;
    float srgb_to_lin[256];
    uint8_t lin_to_srgb[1025];
};

void lcd_canvas_init(LcdCanvas* c, int32_t w, int32_t h, uint8_t r, uint8_t g, uint8_t b);
void lcd_fir5_filter_row_simd(const uint8_t* in_sub, uint8_t* out_sub, int32_t sub_w);
void lcd_composite_glyph(LcdCanvas* c, const SubpixelGlyphMap& gm, uint8_t fg_r, uint8_t fg_g, uint8_t fg_b);

#endif
