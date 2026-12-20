#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "contour.hpp"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

namespace {

constexpr int GRID_W = 128;
constexpr int GRID_H = 128;

void build_alpha_mask(float *field, int w, int h, int seed) {
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            // Keep outer 1-pixel border strictly 0 so every contour closes cleanly inside the frame
            if (x == 0 || y == 0 || x == w - 1 || y == h - 1) {
                field[y * w + x] = 0.0f;
                continue;
            }
            float nx = static_cast<float>(x) * 0.055f;
            float ny = static_cast<float>(y) * 0.055f;
            float n = stb_perlin_fbm_noise3(nx, ny, static_cast<float>(seed) * 0.37f, 2.0f, 0.5f, 4);
            float fbm = 0.5f + 0.5f * n;

            // Blend with two intersecting annular lobes to exercise holes and saddle ambiguities
            float dx1 = static_cast<float>(x - 46);
            float dy1 = static_cast<float>(y - 54);
            float r1 = __builtin_sqrtf(dx1 * dx1 + dy1 * dy1);

            float dx2 = static_cast<float>(x - 82);
            float dy2 = static_cast<float>(y - 74);
            float r2 = __builtin_sqrtf(dx2 * dx2 + dy2 * dy2);

            float blob1 = (r1 < 34.0f) ? (1.0f - r1 / 34.0f) : 0.0f;
            float hole1 = (r1 < 13.0f) ? (1.0f - r1 / 13.0f) : 0.0f;
            float blob2 = (r2 < 30.0f) ? (1.0f - r2 / 30.0f) : 0.0f;

            float val = 0.55f * fbm + 0.85f * (blob1 - 0.9f * hole1 + blob2);
            if (val < 0.0f) val = 0.0f;
            if (val > 1.0f) val = 1.0f;
            field[y * w + x] = val;
        }
    }
}

uint64_t hash_contour_run(const float *field, float iso, float eps, uint64_t seed_hash) {
    ms::PolylineArena raw = ms::create_arena(32768, 2048);
    ms::PolylineArena simp = ms::create_arena(32768, 2048);

    ms::extract_contours(field, GRID_W, GRID_H, iso, &raw);
    ms::ContourMetrics m = ms::simplify_all_loops(&raw, &simp, eps);

    uint64_t h = seed_hash;
    h = glorp_fnv1a64_u64(h, m.raw_loops);
    h = glorp_fnv1a64_u64(h, m.raw_vertices);
    h = glorp_fnv1a64_u64(h, m.simp_vertices);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(m.scaled_area_sum));
    h = glorp_fnv1a64_u64(h, m.scaled_perim_sum);

    if (simp.point_count > 0) {
        // Quantize simplified vertex coordinates to 1/1024 px before XXH64 hashing
        int32_t *qcoords = static_cast<int32_t *>(glorp_malloc(simp.point_count * 2 * sizeof(int32_t)));
        for (uint32_t i = 0; i < simp.point_count; ++i) {
            qcoords[i * 2 + 0] = static_cast<int32_t>(simp.points[i].x * 1024.0f + 0.5f);
            qcoords[i * 2 + 1] = static_cast<int32_t>(simp.points[i].y * 1024.0f + 0.5f);
        }
        uint64_t xh = XXH64(qcoords, simp.point_count * 2 * sizeof(int32_t), h);
        h = glorp_fnv1a64_u64(h, xh);
        glorp_free(qcoords);
    }

    glorp_free(simp.loops);
    glorp_free(simp.points);
    glorp_free(raw.loops);
    glorp_free(raw.points);
    return h;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    float *field = static_cast<float *>(glorp_malloc(GRID_W * GRID_H * sizeof(float)));
    build_alpha_mask(field, GRID_W, GRID_H, 17);

    uint64_t h = glorp_fnv1a64_init();
    h = hash_contour_run(field, 0.45f, 0.50f, h);
    h = hash_contour_run(field, 0.45f, 1.50f, h);
    h = hash_contour_run(field, 0.62f, 0.75f, h);

    build_alpha_mask(field, GRID_W, GRID_H, 42);
    h = hash_contour_run(field, 0.50f, 1.00f, h);

    return h;
}
