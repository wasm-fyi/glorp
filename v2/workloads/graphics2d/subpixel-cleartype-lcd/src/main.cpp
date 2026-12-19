#include "glorp_shim.h"
#include "glyph_outlines.hpp"
#include "subpixel_raster.hpp"
#include "lcd_filter_simd.hpp"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static void draw_text_line(
    LcdCanvas* canvas,
    const FontLibrary* lib,
    const char* text,
    float start_x,
    float baseline_y,
    float font_px,
    uint8_t r,
    uint8_t g,
    uint8_t b
) {
    float x = start_x;
    for (const char* p = text; *p; p++) {
        uint8_t ch = (uint8_t)(*p);
        SubpixelGlyphMap gm = rasterize_glyph_3x(lib, ch, x, baseline_y, font_px);
        if (gm.sub_cov) {
            lcd_composite_glyph(canvas, gm, r, g, b);
            glorp_free(gm.sub_cov);
        }
        if (ch < 128) {
            x += lib->glyphs[ch].advance_em * font_px;
        }
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    FontLibrary lib;
    font_library_init(&lib);

    LcdCanvas canvas;
    lcd_canvas_init(&canvas, 320, 160, 248, 250, 252);

    // Dark-on-light ClearType paragraphs
    draw_text_line(&canvas, &lib, "ClearType LCD Subpixel FIR-5", 10.3f, 28.0f, 18.0f, 20, 28, 42);
    draw_text_line(&canvas, &lib, "Energy-preserving 5-tap RGB filter", 10.7f, 50.0f, 14.0f, 36, 48, 66);
    draw_text_line(&canvas, &lib, "0123456789 WebAssembly SIMD128!", 10.2f, 68.0f, 11.5f, 48, 60, 82);

    // Dark panel in lower half for light-on-dark subpixel compositing
    for (int y = 84; y < 152; y++) {
        for (int x = 8; x < 312; x++) {
            uint8_t* px = canvas.rgba + (y * 320 + x) * 4;
            px[0] = 18; px[1] = 24; px[2] = 38; px[3] = 255;
        }
    }
    draw_text_line(&canvas, &lib, "Inverted Gamma 1.8 LCD Blend", 14.4f, 110.0f, 16.0f, 238, 244, 252);
    draw_text_line(&canvas, &lib, "De-fringed 3x horizontal glyphs", 14.8f, 134.0f, 12.5f, 175, 210, 248);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_bytes(h, canvas.rgba, 320u * 160u * 4u);
    return h;
}
