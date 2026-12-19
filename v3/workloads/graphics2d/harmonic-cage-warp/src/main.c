#include "cage.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>
#include <math.h>
#include <string.h>

#define GRID_N 40
#define IMG_N 64

static inline float edge_fn(Vec2 a, Vec2 b, Vec2 c) {
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

static inline float min3f(float a, float b, float c) {
    float m = a < b ? a : b;
    return m < c ? m : c;
}

static inline float max3f(float a, float b, float c) {
    float m = a > b ? a : b;
    return m > c ? m : c;
}

static uint32_t sample_procedural_tex(float u, float v) {
    int cu = ((int)floorf(u * 8.0f)) & 1;
    int cv = ((int)floorf(v * 8.0f)) & 1;
    float dx = u - 0.5f;
    float dy = v - 0.5f;
    float ring = sinf(sqrtf(dx * dx + dy * dy) * 28.0f) * 0.5f + 0.5f;
    uint8_t r = (uint8_t)(40.0f + 190.0f * (cu ^ cv ? ring : 1.0f - ring));
    uint8_t g = (uint8_t)(70.0f + 150.0f * u);
    uint8_t b = (uint8_t)(90.0f + 140.0f * v);
    return ((uint32_t)r << 24) | ((uint32_t)g << 16) | ((uint32_t)b << 8) | 0xFFu;
}

static void rasterize_warped_quad(uint32_t *fb, Vec2 p00, Vec2 p10, Vec2 p11, Vec2 p01,
                                  float u0, float v0, float u1, float v1) {
    Vec2 tris[2][3] = {
        { p00, p10, p11 },
        { p00, p11, p01 }
    };
    float uvs[2][3][2] = {
        { { u0, v0 }, { u1, v0 }, { u1, v1 } },
        { { u0, v0 }, { u1, v1 }, { u0, v1 } }
    };

    for (int t = 0; t < 2; t++) {
        Vec2 a = tris[t][0], b = tris[t][1], c = tris[t][2];
        float area = edge_fn(a, b, c);
        if (fabsf(area) < 1e-6f) continue;
        float inv_area = 1.0f / area;

        int min_x = (int)floorf(min3f(a.x, b.x, c.x));
        int max_x = (int)ceilf(max3f(a.x, b.x, c.x));
        int min_y = (int)floorf(min3f(a.y, b.y, c.y));
        int max_y = (int)ceilf(max3f(a.y, b.y, c.y));
        if (min_x < 0) min_x = 0;
        if (min_y < 0) min_y = 0;
        if (max_x >= IMG_N) max_x = IMG_N - 1;
        if (max_y >= IMG_N) max_y = IMG_N - 1;

        for (int y = min_y; y <= max_y; y++) {
            for (int x = min_x; x <= max_x; x++) {
                Vec2 pt = { (float)x + 0.5f, (float)y + 0.5f };
                float w0 = edge_fn(b, c, pt) * inv_area;
                float w1 = edge_fn(c, a, pt) * inv_area;
                float w2 = edge_fn(a, b, pt) * inv_area;
                if (w0 >= -1e-4f && w1 >= -1e-4f && w2 >= -1e-4f) {
                    float u = w0 * uvs[t][0][0] + w1 * uvs[t][1][0] + w2 * uvs[t][2][0];
                    float v = w0 * uvs[t][0][1] + w1 * uvs[t][1][1] + w2 * uvs[t][2][1];
                    fb[y * IMG_N + x] = sample_procedural_tex(u, v);
                }
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    /* 12-vertex non-convex character/hourglass cage in [4..60]^2 */
    static const Vec2 rest_verts[12] = {
        { 12.0f,  6.0f }, { 32.0f, 12.0f }, { 52.0f,  6.0f },
        { 58.0f, 22.0f }, { 46.0f, 32.0f }, { 58.0f, 46.0f },
        { 50.0f, 58.0f }, { 32.0f, 52.0f }, { 14.0f, 58.0f },
        {  6.0f, 46.0f }, { 18.0f, 32.0f }, {  6.0f, 22.0f }
    };

    Cage2D rest;
    rest.n = 12;
    for (int i = 0; i < 12; i++) rest.v[i] = rest_verts[i];
    cage_precompute_edges(&rest);

    int total_grid = GRID_N * GRID_N;
    uint8_t *inside = (uint8_t *)glorp_malloc((size_t)total_grid);
    float *mvc_table = (float *)glorp_malloc((size_t)total_grid * MAX_CAGE_VERTS * sizeof(float));
    CageWeights *green_table = (CageWeights *)glorp_malloc((size_t)total_grid * sizeof(CageWeights));
    Vec2 *warped_mvc = (Vec2 *)glorp_malloc((size_t)total_grid * sizeof(Vec2));
    Vec2 *warped_green = (Vec2 *)glorp_malloc((size_t)total_grid * sizeof(Vec2));
    uint32_t *fb = (uint32_t *)glorp_malloc((size_t)(IMG_N * IMG_N) * sizeof(uint32_t));

    int interior_count = 0;
    for (int gy = 0; gy < GRID_N; gy++) {
        for (int gx = 0; gx < GRID_N; gx++) {
            int idx = gy * GRID_N + gx;
            Vec2 p = { 4.0f + (float)gx * (56.0f / (GRID_N - 1)),
                       4.0f + (float)gy * (56.0f / (GRID_N - 1)) };
            inside[idx] = (uint8_t)point_in_cage(&rest, p);
            if (inside[idx]) {
                interior_count++;
                compute_mvc_weights(&rest, p, mvc_table + idx * MAX_CAGE_VERTS);
                compute_green_weights(&rest, p, &green_table[idx]);
            } else {
                memset(mvc_table + idx * MAX_CAGE_VERTS, 0, MAX_CAGE_VERTS * sizeof(float));
                memset(&green_table[idx], 0, sizeof(CageWeights));
            }
        }
    }

    uint64_t h = 14695981039346656037ULL;
    for (int pose = 0; pose < 3; pose++) {
        Cage2D def = rest;
        float bend = 4.5f * (float)(pose + 1);
        float twist = 0.22f * (float)(pose + 1);
        for (int i = 0; i < def.n; i++) {
            float dx = def.v[i].x - 32.0f;
            float dy = def.v[i].y - 32.0f;
            float ang = twist * (dy / 26.0f);
            float c = cosf(ang), s = sinf(ang);
            def.v[i].x = 32.0f + dx * c - dy * s + bend * (dy * dy / 900.0f);
            def.v[i].y = 32.0f + dx * s + dy * c * 0.92f;
        }
        cage_precompute_edges(&def);

        warp_mesh_mvc_simd(&def, mvc_table, total_grid, warped_mvc);
        warp_mesh_green_simd(&rest, &def, green_table, total_grid, warped_green);

        memset(fb, 0, (size_t)(IMG_N * IMG_N) * sizeof(uint32_t));
        for (int gy = 0; gy + 1 < GRID_N; gy++) {
            for (int gx = 0; gx + 1 < GRID_N; gx++) {
                int i00 = gy * GRID_N + gx;
                int i10 = i00 + 1;
                int i01 = i00 + GRID_N;
                int i11 = i01 + 1;
                if (inside[i00] && inside[i10] && inside[i01] && inside[i11]) {
                    float u0 = (float)gx / (GRID_N - 1);
                    float v0 = (float)gy / (GRID_N - 1);
                    float u1 = (float)(gx + 1) / (GRID_N - 1);
                    float v1 = (float)(gy + 1) / (GRID_N - 1);
                    rasterize_warped_quad(fb, warped_mvc[i00], warped_mvc[i10],
                                          warped_mvc[i11], warped_mvc[i01], u0, v0, u1, v1);
                }
            }
        }
        h = XXH64(fb, (size_t)(IMG_N * IMG_N) * sizeof(uint32_t), h);

        /* Also hash quantized Green-warped interior coordinates */
        for (int i = 0; i < total_grid; i++) {
            if (inside[i]) {
                int32_t qx = (int32_t)(warped_green[i].x * 64.0f);
                int32_t qy = (int32_t)(warped_green[i].y * 64.0f);
                h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)qx << 32) | (uint32_t)qy);
            }
        }
    }

    h = glorp_fnv1a64_u64(h, (uint64_t)interior_count);
    return h;
}
