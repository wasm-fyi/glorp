#include "glorp_shim.h"
#include "gradient.h"
#include <string.h>

#define CANVAS_W 256
#define CANVAS_H 256

uint64_t benchmark(void) {
    glorp_heap_reset();

    size_t fb_bytes = (size_t)CANVAS_W * (size_t)CANVAS_H * 4u;
    uint8_t *fb = (uint8_t *)glorp_malloc(fb_bytes);
    if (!fb) return 1;
    memset(fb, 0, fb_bytes);

    Canvas canvas = { .width = CANVAS_W, .height = CANVAS_H, .rgba = fb };

    static const GradientStop warm_stops[] = {
        { 0.00f,  18,  22,  46, 255 },
        { 0.28f, 198,  52,  92, 255 },
        { 0.62f, 245, 166,  35, 255 },
        { 1.00f, 252, 244, 196, 255 }
    };
    static const GradientStop cool_stops[] = {
        { 0.00f,  10,  42,  66, 240 },
        { 0.45f,  26, 158, 178, 255 },
        { 0.80f, 120, 232, 184, 230 },
        { 1.00f, 235, 250, 255, 200 }
    };
    static const GradientStop prism_stops[] = {
        { 0.00f, 255,  64,  96, 255 },
        { 0.33f,  64, 210, 140, 255 },
        { 0.66f,  68, 120, 255, 255 },
        { 1.00f, 255,  64,  96, 255 }
    };

    GradientLUT lut_warm, lut_cool, lut_prism;
    gradient_build_lut(&lut_warm, warm_stops, 4);
    gradient_build_lut(&lut_cool, cool_stops, 4);
    gradient_build_lut(&lut_prism, prism_stops, 4);

    /* Background full-canvas diagonal linear backdrop */
    GradientPaint bg;
    gradient_init_linear(&bg, 0.0f, 0.0f, 256.0f, 256.0f, SPREAD_PAD, &lut_warm);
    gradient_fill_rect(&canvas, 0, 0, 256, 256, &bg);

    /* 3x3 grid testing all 3 gradient kinds x 3 spread modes */
    const SpreadMode spreads[3] = { SPREAD_PAD, SPREAD_REFLECT, SPREAD_REPEAT };
    for (int row = 0; row < 3; row++) {
        for (int col = 0; col < 3; col++) {
            int tx = 8 + col * 82;
            int ty = 8 + row * 82;
            int tw = 76;
            int th = 76;
            float cx = (float)tx + 38.0f;
            float cy = (float)ty + 38.0f;

            GradientPaint gp;
            if (row == 0) {
                gradient_init_linear(&gp, (float)tx + 18.0f, (float)ty + 18.0f,
                                     (float)tx + 44.0f, (float)ty + 40.0f,
                                     spreads[col], &lut_cool);
            } else if (row == 1) {
                gradient_init_radial2(&gp, cx - 10.0f, cy - 8.0f, 4.0f,
                                      cx + 4.0f, cy + 4.0f, 26.0f,
                                      spreads[col], &lut_warm);
            } else {
                float sweep = (col == 0) ? 4.2f : (col == 1 ? 2.1f : 1.5707963f);
                gradient_init_conic(&gp, cx, cy, 0.35f * (float)(col + 1), sweep,
                                    spreads[col], &lut_prism);
            }
            gradient_fill_rounded_rect(&canvas, tx, ty, tw, th, 12.0f, &gp);
        }
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_bytes(h, fb, fb_bytes);
    return h;
}
