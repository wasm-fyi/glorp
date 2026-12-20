#include "pyramid.hpp"
#include <math.h>

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

namespace lp {

void generate_exposure_pair(
    Pixel4f *img_under,
    Pixel4f *img_over,
    Pixel4f *mask,
    uint32_t variant
) {
    float z = 0.42f + 0.61f * static_cast<float>(variant);
    for (int y = 0; y < BASE_H; y++) {
        float fy = static_cast<float>(y);
        for (int x = 0; x < BASE_W; x++) {
            float fx = static_cast<float>(x);
            float n1 = stb_perlin_fbm_noise3(fx * 0.035f, fy * 0.035f, z, 2.0f, 0.5f, 4);
            float n2 = stb_perlin_fbm_noise3(fx * 0.08f, fy * 0.08f, z + 1.7f, 2.0f, 0.5f, 3);
            float dx = (fx - 64.0f) / 48.0f;
            float dy = (fy - 64.0f) / 48.0f;
            float radial = expf(-(dx * dx + dy * dy) * 1.4f);

            int idx = y * BASE_W + x;

            // Under-exposed warm sky / highlight details
            float ur = 135.0f + 70.0f * n1 + 45.0f * radial;
            float ug = 95.0f + 55.0f * n1 + 35.0f * sinf(fx * 0.09f);
            float ub = 70.0f + 45.0f * n2 + 30.0f * cosf(fy * 0.09f);
            img_under[idx] = { ur, ug, ub, 255.0f };

            // Over-exposed cool shadow / foreground details
            float or_ = 75.0f + 50.0f * n2 + 40.0f * sinf(fy * 0.12f);
            float og  = 120.0f + 65.0f * n1 + 35.0f * radial;
            float ob  = 165.0f + 60.0f * n1 + 40.0f * cosf(fx * 0.11f);
            img_over[idx] = { or_, og, ob, 255.0f };

            // Soft feathered diagonal + Perlin mask in [0, 1]
            float seam = (fx + fy - 128.0f) * 0.05f + 1.8f * n2 + (variant == 1 ? 0.6f : -0.4f);
            float m = 1.0f / (1.0f + expf(-seam));
            mask[idx] = { m, m, m, m };
        }
    }
}

} // namespace lp
