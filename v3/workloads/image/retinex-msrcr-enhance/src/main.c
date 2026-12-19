#include "msrcr.h"
#include "glorp_shim.h"
#include "xxhash.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#include <math.h>
#include <stdint.h>

static void synthesize_lowlight_scene(ImagePlanesF32 *img, int w, int h, int scene_idx) {
    const size_t n = (size_t)w * (size_t)h;
    img->width = w;
    img->height = h;
    img->r = (float *)glorp_malloc(n * sizeof(float));
    img->g = (float *)glorp_malloc(n * sizeof(float));
    img->b = (float *)glorp_malloc(n * sizeof(float));

    const float warm_r = (scene_idx == 0) ? 1.28f : 0.76f;
    const float warm_g = (scene_idx == 0) ? 0.96f : 1.05f;
    const float warm_b = (scene_idx == 0) ? 0.62f : 1.32f;

    for (int y = 0; y < h; y++) {
        float ny = (float)y / (float)h;
        for (int x = 0; x < w; x++) {
            float nx = (float)x / (float)w;

            // Spatially varying non-uniform illumination + deep shadow corner
            float dx = nx - (scene_idx == 0 ? 0.25f : 0.75f);
            float dy = ny - 0.30f;
            float spot = expf(-(dx * dx + dy * dy) * 3.8f);
            float illum = 0.08f + 0.88f * spot;

            // Procedural surface reflectance via stb_perlin FBM
            float n1 = stb_perlin_fbm_noise3(nx * 5.0f, ny * 5.0f, (float)scene_idx * 1.7f, 2.0f, 0.5f, 4);
            float base_r = 0.42f + 0.28f * n1;
            float base_g = 0.46f + 0.24f * stb_perlin_noise3_seed(nx * 7.0f, ny * 7.0f, 0.5f, 0, 0, 0, 17 + scene_idx);
            float base_b = 0.38f + 0.25f * sinf((nx + ny) * 9.0f);

            // High-frequency architectural structures in shadow
            if (x >= 20 && x < 68 && y >= 52 && y < 104) {
                int checker = ((x / 8) + (y / 8)) & 1;
                base_r = checker ? 0.82f : 0.24f;
                base_g = checker ? 0.32f : 0.64f;
                base_b = checker ? 0.28f : 0.76f;
            }
            if ((x - 115) * (x - 115) + (y - 78) * (y - 78) < 22 * 22) {
                base_r = 0.88f;
                base_g = 0.72f;
                base_b = 0.22f;
            }

            if (base_r < 0.02f) base_r = 0.02f;
            if (base_g < 0.02f) base_g = 0.02f;
            if (base_b < 0.02f) base_b = 0.02f;

            size_t idx = (size_t)y * (size_t)w + (size_t)x;
            float r = 255.0f * base_r * illum * warm_r;
            float g = 255.0f * base_g * illum * warm_g;
            float b = 255.0f * base_b * illum * warm_b;
            img->r[idx] = (r < 1.0f) ? 1.0f : (r > 255.0f ? 255.0f : r);
            img->g[idx] = (g < 1.0f) ? 1.0f : (g > 255.0f ? 255.0f : g);
            img->b[idx] = (b < 1.0f) ? 1.0f : (b > 255.0f ? 255.0f : b);
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    const int w = 160;
    const int h = 120;
    const size_t rgb_bytes = (size_t)w * (size_t)h * 3u;
    uint8_t *out_rgb = (uint8_t *)glorp_malloc(rgb_bytes);

    MsrcrParams params = {
        .sigmas = { 3.0f, 10.0f, 28.0f },
        .weights = { 1.0f / 3.0f, 1.0f / 3.0f, 1.0f / 3.0f },
        .alpha = 125.0f,
        .beta = 46.0f,
        .gain = 192.0f,
        .offset = -30.0f,
        .low_clip = 0.01f,
        .high_clip = 0.99f,
    };

    uint64_t acc = glorp_fnv1a64_init();
    for (int scene = 0; scene < 2; scene++) {
        ImagePlanesF32 img;
        synthesize_lowlight_scene(&img, w, h, scene);

        uint64_t stats_h = 0;
        msrcr_enhance(&img, out_rgb, &params, &stats_h);

        uint64_t xxh = (uint64_t)XXH64(out_rgb, rgb_bytes, (XXH64_hash_t)(0x524554494E455800ULL + (uint64_t)scene));
        acc = glorp_fnv1a64_u64(acc, stats_h);
        acc = glorp_fnv1a64_u64(acc, xxh);

        // Record mean RGB balance check
        uint64_t sr = 0, sg = 0, sb = 0;
        for (size_t i = 0; i < (size_t)w * (size_t)h; i++) {
            sr += out_rgb[i * 3 + 0];
            sg += out_rgb[i * 3 + 1];
            sb += out_rgb[i * 3 + 2];
        }
        acc = glorp_fnv1a64_u64(acc, sr ^ (sg << 21) ^ (sb << 42));
    }
    return acc;
}
