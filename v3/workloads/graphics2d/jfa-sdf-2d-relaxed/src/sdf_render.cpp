#include "jfa.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

namespace jfa {

namespace {

static inline float median3(float a, float b, float c) {
    float mn = a < b ? a : b;
    float mx = a > b ? a : b;
    return c < mn ? mn : (c > mx ? mx : c);
}

static inline uint8_t quant_sdf_u8(float d, float range) {
    float norm = 0.5f + d / (2.0f * range);
    if (norm < 0.0f) norm = 0.0f;
    if (norm > 1.0f) norm = 1.0f;
    int v = static_cast<int>(norm * 255.0f + 0.5f);
    if (v < 0) v = 0;
    if (v > 255) v = 255;
    return static_cast<uint8_t>(v);
}

}  // namespace

uint64_t render_and_encode_sdf(
    const SdfScene &scene,
    const float *sdf_all,
    const float *sdf_r,
    const float *sdf_g,
    const float *sdf_b,
    const SeedGrid &voronoi
) {
    uint8_t *rgba = static_cast<uint8_t *>(glorp_malloc(GRID_N * 4));
    uint32_t inside_pixels = 0;
    uint32_t iso_ring_pixels = 0;
    uint32_t voronoi_boundaries = 0;

    for (int y = 0; y < GRID_H; ++y) {
        for (int x = 0; x < GRID_W; ++x) {
            const int idx = y * GRID_W + x;
            const float mr = sdf_r[idx];
            const float mg = sdf_g[idx];
            const float mb = sdf_b[idx];
            const float msdf = median3(mr, mg, mb);
            const float esdf = sdf_all[idx];

            if (scene.inside_mask[idx]) ++inside_pixels;
            if (fabsf(esdf) < 3.5f) ++iso_ring_pixels;

            const uint32_t vid = voronoi.id[idx];
            if (x + 1 < GRID_W && voronoi.id[idx + 1] != vid) ++voronoi_boundaries;
            if (y + 1 < GRID_H && voronoi.id[idx + GRID_W] != vid) ++voronoi_boundaries;

            const float vx = static_cast<float>(x) - voronoi.sx[idx];
            const float vy = static_cast<float>(y) - voronoi.sy[idx];
            const float vdist = sqrtf(vx * vx + vy * vy);

            const uint8_t r8 = quant_sdf_u8(mr, 16.0f);
            const uint8_t g8 = quant_sdf_u8(mg, 16.0f);
            const uint8_t b8 = quant_sdf_u8(mb, 16.0f);
            const uint8_t a8 = static_cast<uint8_t>(
                (quant_sdf_u8(msdf, 16.0f) ^ static_cast<uint8_t>(vdist * 2.0f) ^ static_cast<uint8_t>(vid * 37u))
            );

            rgba[idx * 4 + 0] = r8;
            rgba[idx * 4 + 1] = g8;
            rgba[idx * 4 + 2] = b8;
            rgba[idx * 4 + 3] = a8;
        }
    }

    qoi_desc desc;
    desc.width = GRID_W;
    desc.height = GRID_H;
    desc.channels = 4;
    desc.colorspace = QOI_LINEAR;

    int encoded_len = 0;
    void *encoded = qoi_encode(rgba, &desc, &encoded_len);
    if (!encoded || encoded_len <= 0) return 0;

    uint64_t h = XXH64(encoded, static_cast<size_t>(encoded_len), 0x4A46415F53444633ULL);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(encoded_len));
    h = glorp_fnv1a64_u64(h, inside_pixels);
    h = glorp_fnv1a64_u64(h, iso_ring_pixels);
    h = glorp_fnv1a64_u64(h, voronoi_boundaries);
    h = XXH64(voronoi.id, static_cast<size_t>(GRID_N) * sizeof(uint32_t), h);

    glorp_free(encoded);
    glorp_free(rgba);
    return h;
}

}  // namespace jfa
