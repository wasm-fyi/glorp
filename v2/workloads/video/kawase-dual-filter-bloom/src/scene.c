#include "kawase.h"
#include <math.h>

void kawase_synthesize_hdr_scene(BloomMip *hdr_base, int32_t frame_idx) {
    const int32_t w = hdr_base->width;
    const int32_t h = hdr_base->height;
    const float phase = (float)frame_idx * 0.4f;

    for (int32_t y = 0; y < h; y++) {
        float ny = ((float)y + 0.5f) / (float)h;
        for (int32_t x = 0; x < w; x++) {
            float nx = ((float)x + 0.5f) / (float)w;

            /* Dark nocturnal base city backdrop */
            float r = 0.04f + 0.08f * (1.0f - ny);
            float g = 0.05f + 0.09f * (1.0f - ny);
            float b = 0.11f + 0.15f * (1.0f - ny);

            /* Bright HDR neon sign bars (intensity 6..12) */
            if (x >= 36 && x < 108 && y >= 42 && y < 52) {
                r += 9.5f;
                g += 1.4f;
                b += 4.8f;
            }
            if (x >= 148 && x < 216 && y >= 68 && y < 76) {
                r += 1.2f;
                g += 7.8f;
                b += 10.5f;
            }

            /* Circular specular streetlamp halos */
            float lx = nx - (0.28f + 0.05f * (float)frame_idx);
            float ly = (ny - 0.65f) * ((float)h / (float)w);
            float d2 = lx * lx + ly * ly;
            if (d2 < 0.0022f) {
                float core = (0.0022f - d2) / 0.0022f;
                float amp = 14.0f * core * core;
                r += amp * 1.0f;
                g += amp * 0.82f;
                b += amp * 0.38f;
            }

            /* Second warm specular highlight + sub-pixel firefly peak */
            float rx = nx - 0.76f;
            float ry = (ny - 0.32f) * ((float)h / (float)w);
            float rd2 = rx * rx + ry * ry;
            if (rd2 < 0.0014f) {
                float core = (0.0014f - rd2) / 0.0014f;
                r += 11.0f * core;
                g += 9.0f * core;
                b += 7.5f * core;
            }
            if (((x * 37 + y * 53 + frame_idx * 19) & 1023) == 7) {
                r += 18.0f;
                g += 18.0f;
                b += 18.0f;
            }

            /* Subtle wet-pavement reflection below y = 0.75 */
            if (ny > 0.75f) {
                float ripple = 0.5f + 0.5f * sinf(ny * 120.0f + phase + nx * 24.0f);
                r += 0.35f * ripple;
                g += 0.25f * ripple;
                b += 0.45f * ripple;
            }

            size_t idx = (size_t)(y * w + x) * 4u;
            hdr_base->rgba[idx + 0] = r;
            hdr_base->rgba[idx + 1] = g;
            hdr_base->rgba[idx + 2] = b;
            hdr_base->rgba[idx + 3] = 1.0f;
        }
    }
}
