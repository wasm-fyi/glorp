#include "slic.h"
#include "glorp_shim.h"
#include <math.h>
#include <stdlib.h>

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static inline uint8_t clamp_u8(float v) {
    if (v <= 0.0f) return 0;
    if (v >= 255.0f) return 255;
    return (uint8_t)(v + 0.5f);
}

void synth_generate_scene(SlicImage *img, uint32_t seed) {
    int w = img->width;
    int h = img->height;
    img->rgb = (uint8_t *)malloc((size_t)w * (size_t)h * 3u);
    int pseed = (int)(seed & 0xffu);

    for (int y = 0; y < h; y++) {
        float ny = (float)y / (float)h;
        for (int x = 0; x < w; x++) {
            float nx = (float)x / (float)w;

            /* Multi-octave Perlin noise background */
            float n1 = stb_perlin_fbm_noise3(nx * 5.0f, ny * 5.0f, 0.35f, 2.0f, 0.5f, 3);
            float n2 = stb_perlin_noise3_seed(nx * 9.0f, ny * 9.0f, 1.2f, 0, 0, 0, pseed);

            float r = 70.0f + 110.0f * nx + 55.0f * n1;
            float g = 90.0f + 95.0f * ny + 50.0f * n2;
            float b = 140.0f - 60.0f * nx + 60.0f * (n1 - n2);

            /* Foreground geometric regions with distinct chromatic boundaries */
            float dx0 = (float)(x - w / 3);
            float dy0 = (float)(y - h / 2);
            if (dx0 * dx0 + dy0 * dy0 < (float)(h * h) * 0.09f) {
                r = 215.0f + 25.0f * n2;
                g = 68.0f + 20.0f * n1;
                b = 52.0f;
            }

            if (x > (w * 5) / 9 && x < (w * 8) / 9 && y > h / 6 && y < (h * 4) / 7) {
                int checker = (((x / 6) + (y / 6)) & 1);
                r = checker ? 45.0f : 72.0f;
                g = 175.0f + 35.0f * n1;
                b = checker ? 185.0f : 120.0f;
            }

            float dx1 = (float)(x - (w * 3) / 4);
            float dy1 = (float)(y - (h * 3) / 4);
            if (fabsf(dx1) + fabsf(dy1) < (float)h * 0.22f) {
                r = 230.0f - 20.0f * n1;
                g = 200.0f + 20.0f * n2;
                b = 48.0f;
            }

            size_t idx = ((size_t)y * (size_t)w + (size_t)x) * 3u;
            img->rgb[idx + 0] = clamp_u8(r);
            img->rgb[idx + 1] = clamp_u8(g);
            img->rgb[idx + 2] = clamp_u8(b);
        }
    }
}
