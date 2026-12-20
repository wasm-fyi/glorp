#include "scene_gen.hpp"
#include <math.h>
#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static inline float clampf_01(float v) {
    if (v < 0.0f) return 0.0f;
    if (v > 255.0f) return 255.0f;
    return v;
}

void synthesize_foliage_frame(float *rgba_out, int frame_idx) {
    float t = static_cast<float>(frame_idx) * 0.25f;
    float wind_x = sinf(t * 1.1f) * 1.8f;
    float wind_y = cosf(t * 0.7f) * 0.8f;
    float exposure = 1.0f + 0.02f * sinf(t * 0.5f);

    // Moving foreground objects after warmup frames (frames 0..5 establish background)
    bool has_fg = (frame_idx >= 6);
    float obj1_x = 12.0f + static_cast<float>(frame_idx - 6) * 5.8f;
    float obj1_y = 42.0f + 4.0f * sinf(t * 1.4f);

    float obj2_x = 80.0f - static_cast<float>(frame_idx - 6) * 4.5f;
    float obj2_y = 26.0f + 3.0f * cosf(t * 0.9f);

    for (int y = 0; y < FRAME_H; ++y) {
        for (int x = 0; x < FRAME_W; ++x) {
            float fx = static_cast<float>(x);
            float fy = static_cast<float>(y);

            // Swaying canopy in upper half, textured path/grass in lower half
            float sway = (y < 44) ? (wind_x * (44.0f - fy) * 0.045f) : (wind_x * 0.15f);
            float n1 = stb_perlin_fbm_noise3((fx + sway) * 0.09f, (fy + wind_y * 0.4f) * 0.09f, t * 0.18f, 2.0f, 0.5f, 3);
            float n2 = stb_perlin_noise3((fx - sway * 0.7f) * 0.22f, fy * 0.22f, 1.7f + t * 0.12f, 0, 0, 0);

            float r, g, b;
            if (y < 40) {
                // Foliage canopy + sky gaps
                float leaf = 0.5f + 0.5f * n1 + 0.25f * n2;
                if (leaf > 0.78f) {
                    // Sky flicker behind leaves (multimodal background!)
                    r = 165.0f + 25.0f * n2;
                    g = 198.0f + 20.0f * n2;
                    b = 228.0f + 15.0f * n1;
                } else {
                    r = 46.0f + 38.0f * leaf;
                    g = 96.0f + 68.0f * leaf;
                    b = 38.0f + 26.0f * leaf;
                }
            } else {
                // Ground path with dappled leaf shadows
                float soil = 0.5f + 0.35f * n1 + 0.15f * n2;
                r = 108.0f + 35.0f * soil;
                g = 98.0f + 32.0f * soil;
                b = 76.0f + 22.0f * soil;
            }

            r *= exposure;
            g *= exposure;
            b *= exposure;

            if (has_fg) {
                // Foreground object 1: red/orange moving target + cast shadow below
                float dx1 = (fx - obj1_x) / 7.5f;
                float dy1 = (fy - obj1_y) / 11.0f;
                if (dx1 * dx1 + dy1 * dy1 <= 1.0f) {
                    r = 212.0f + 18.0f * n2;
                    g = 62.0f + 14.0f * n1;
                    b = 48.0f + 12.0f * n2;
                } else {
                    float sdx = (fx - (obj1_x + 4.5f)) / 8.0f;
                    float sdy = (fy - (obj1_y + 10.5f)) / 4.0f;
                    if (sdx * sdx + sdy * sdy <= 1.0f) {
                        r *= 0.62f;
                        g *= 0.62f;
                        b *= 0.62f;
                    }
                }

                // Foreground object 2: blue/cyan moving target
                float dx2 = fx - obj2_x;
                float dy2 = fy - obj2_y;
                if (fabsf(dx2) <= 6.0f && fabsf(dy2) <= 6.0f) {
                    r = 45.0f + 10.0f * n1;
                    g = 135.0f + 22.0f * n2;
                    b = 220.0f + 15.0f * n1;
                }
            }

            int idx = (y * FRAME_W + x) * 4;
            rgba_out[idx + 0] = clampf_01(r);
            rgba_out[idx + 1] = clampf_01(g);
            rgba_out[idx + 2] = clampf_01(b);
            rgba_out[idx + 3] = 0.0f;
        }
    }
}
