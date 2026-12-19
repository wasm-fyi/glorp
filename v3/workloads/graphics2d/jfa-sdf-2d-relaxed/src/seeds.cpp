#include "jfa.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

namespace jfa {

namespace {

struct Vec2 {
    float x;
    float y;
};

void plot_seed(SeedGrid &g, int x, int y, float sx, float sy, uint32_t id) {
    if (x < 0 || x >= g.width || y < 0 || y >= g.height) return;
    const int idx = y * g.width + x;
    const float dx = static_cast<float>(x) - sx;
    const float dy = static_cast<float>(y) - sy;
    const float d2 = dx * dx + dy * dy;
    if (g.id[idx] == 0) {
        g.sx[idx] = sx;
        g.sy[idx] = sy;
        g.id[idx] = id;
    } else {
        const float odx = static_cast<float>(x) - g.sx[idx];
        const float ody = static_cast<float>(y) - g.sy[idx];
        if (d2 < odx * odx + ody * ody) {
            g.sx[idx] = sx;
            g.sy[idx] = sy;
            g.id[idx] = id;
        }
    }
}

void rasterize_segment_seeds(
    SeedGrid &all_grid,
    SeedGrid &chan_grid,
    Vec2 a,
    Vec2 b,
    uint32_t seg_id
) {
    const float dx = b.x - a.x;
    const float dy = b.y - a.y;
    const float len = sqrtf(dx * dx + dy * dy);
    const int steps = static_cast<int>(ceilf(len * 2.0f)) + 1;
    for (int i = 0; i <= steps; ++i) {
        const float t = steps > 0 ? static_cast<float>(i) / static_cast<float>(steps) : 0.0f;
        const float px = a.x + dx * t;
        const float py = a.y + dy * t;
        // Quantize seed to exact quarter-pixel so float distances remain exact across FMA/non-FMA
        const float qx = floorf(px * 4.0f + 0.5f) * 0.25f;
        const float qy = floorf(py * 4.0f + 0.5f) * 0.25f;
        const int ix = static_cast<int>(floorf(qx + 0.5f));
        const int iy = static_cast<int>(floorf(qy + 0.5f));
        plot_seed(all_grid, ix, iy, qx, qy, seg_id);
        plot_seed(chan_grid, ix, iy, qx, qy, seg_id);
    }
}

void fill_polygon_winding(
    const Vec2 *pts,
    int n_pts,
    uint8_t *mask,
    int w,
    int h,
    uint8_t xor_val
) {
    for (int y = 0; y < h; ++y) {
        const float py = static_cast<float>(y) + 0.5f;
        for (int x = 0; x < w; ++x) {
            const float px = static_cast<float>(x) + 0.5f;
            int winding = 0;
            for (int i = 0; i < n_pts; ++i) {
                const Vec2 a = pts[i];
                const Vec2 b = pts[(i + 1) % n_pts];
                if (a.y <= py) {
                    if (b.y > py) {
                        const float cross = (b.x - a.x) * (py - a.y) - (px - a.x) * (b.y - a.y);
                        if (cross > 0.0f) ++winding;
                    }
                } else {
                    if (b.y <= py) {
                        const float cross = (b.x - a.x) * (py - a.y) - (px - a.x) * (b.y - a.y);
                        if (cross < 0.0f) --winding;
                    }
                }
            }
            if (winding != 0) {
                mask[y * w + x] ^= xor_val;
            }
        }
    }
}

}  // namespace

SeedGrid alloc_seed_grid(int w, int h) {
    SeedGrid g;
    g.width = w;
    g.height = h;
    const size_t n = static_cast<size_t>(w) * static_cast<size_t>(h);
    g.sx = static_cast<float *>(glorp_malloc(n * sizeof(float)));
    g.sy = static_cast<float *>(glorp_malloc(n * sizeof(float)));
    g.id = static_cast<uint32_t *>(glorp_malloc(n * sizeof(uint32_t)));
    clear_seed_grid(g);
    return g;
}

void clear_seed_grid(SeedGrid &g) {
    const int n = g.width * g.height;
    for (int i = 0; i < n; ++i) {
        g.sx[i] = INF_COORD;
        g.sy[i] = INF_COORD;
        g.id[i] = 0;
    }
}

void copy_seed_grid(SeedGrid &dst, const SeedGrid &src) {
    const size_t n = static_cast<size_t>(src.width) * static_cast<size_t>(src.height);
    memcpy(dst.sx, src.sx, n * sizeof(float));
    memcpy(dst.sy, src.sy, n * sizeof(float));
    memcpy(dst.id, src.id, n * sizeof(uint32_t));
}

void build_vector_glyph_scene(SdfScene &scene) {
    scene.inside_mask = static_cast<uint8_t *>(glorp_calloc(GRID_N, 1));
    scene.edge_channel = static_cast<uint8_t *>(glorp_calloc(GRID_N, 1));
    scene.boundary_all = alloc_seed_grid(GRID_W, GRID_H);
    for (int c = 0; c < 3; ++c) {
        scene.chan_seeds[c] = alloc_seed_grid(GRID_W, GRID_H);
    }

    // Outer 10-point concave star polygon (with 3-channel MSDF edge coloring)
    constexpr int STAR_N = 10;
    Vec2 star[STAR_N];
    const float cx = 128.0f;
    const float cy = 128.0f;
    for (int i = 0; i < STAR_N; ++i) {
        const float ang = static_cast<float>(i) * (3.14159265f * 2.0f / STAR_N) - 0.2f;
        const float r = (i & 1) ? 46.0f : 102.0f;
        star[i] = {cx + cosf(ang) * r, cy + sinf(ang) * r};
    }
    fill_polygon_winding(star, STAR_N, scene.inside_mask, GRID_W, GRID_H, 1);

    for (int i = 0; i < STAR_N; ++i) {
        const int ch = i % 3;
        const Vec2 a = star[i];
        const Vec2 b = star[(i + 1) % STAR_N];
        // Each edge populates two channels in MSDF style so sharp corners stay crisp
        rasterize_segment_seeds(scene.boundary_all, scene.chan_seeds[ch], a, b, static_cast<uint32_t>(i + 1));
        rasterize_segment_seeds(scene.boundary_all, scene.chan_seeds[(ch + 1) % 3], a, b, static_cast<uint32_t>(i + 1));
    }

    // Inner hexagonal cutout hole (XOR winding -> hole inside star)
    constexpr int HEX_N = 6;
    Vec2 hex[HEX_N];
    for (int i = 0; i < HEX_N; ++i) {
        const float ang = static_cast<float>(i) * (3.14159265f * 2.0f / HEX_N) + 0.15f;
        hex[i] = {cx + cosf(ang) * 26.0f, cy + sinf(ang) * 26.0f};
    }
    fill_polygon_winding(hex, HEX_N, scene.inside_mask, GRID_W, GRID_H, 1);
    for (int i = 0; i < HEX_N; ++i) {
        const int ch = (i + 1) % 3;
        rasterize_segment_seeds(
            scene.boundary_all,
            scene.chan_seeds[ch],
            hex[i],
            hex[(i + 1) % HEX_N],
            static_cast<uint32_t>(100 + i)
        );
    }

    // Corner decorative quadratic Bezier leaf shapes
    constexpr int LEAF_SEGS = 16;
    Vec2 leaf[LEAF_SEGS];
    for (int s = 0; s < 4; ++s) {
        const float ox = (s & 1) ? 216.0f : 40.0f;
        const float oy = (s & 2) ? 216.0f : 40.0f;
        for (int i = 0; i < LEAF_SEGS; ++i) {
            const float t = static_cast<float>(i) * (3.14159265f * 2.0f / LEAF_SEGS);
            const float rx = 18.0f * cosf(t) + 5.0f * cosf(2.0f * t);
            const float ry = 18.0f * sinf(t) - 5.0f * sinf(2.0f * t);
            leaf[i] = {ox + rx, oy + ry};
        }
        fill_polygon_winding(leaf, LEAF_SEGS, scene.inside_mask, GRID_W, GRID_H, 1);
        for (int i = 0; i < LEAF_SEGS; ++i) {
            const int ch = (s + i) % 3;
            rasterize_segment_seeds(
                scene.boundary_all,
                scene.chan_seeds[ch],
                leaf[i],
                leaf[(i + 1) % LEAF_SEGS],
                static_cast<uint32_t>(200 + s * 32 + i)
            );
        }
    }
}

void seed_voronoi_sites(SeedGrid &grid, uint64_t rng_seed, int count) {
    clear_seed_grid(grid);
    uint64_t state = rng_seed;
    for (int i = 0; i < count; ++i) {
        const uint64_t r1 = glorp_splitmix64(&state);
        const uint64_t r2 = glorp_splitmix64(&state);
        const int x = static_cast<int>(r1 % static_cast<uint64_t>(grid.width));
        const int y = static_cast<int>(r2 % static_cast<uint64_t>(grid.height));
        // Quarter-pixel jittered Voronoi sites for exact FMA/non-FMA agreement
        const float qx = static_cast<float>(x) + static_cast<float>((r1 >> 16) & 3u) * 0.25f;
        const float qy = static_cast<float>(y) + static_cast<float>((r2 >> 16) & 3u) * 0.25f;
        plot_seed(grid, x, y, qx, qy, static_cast<uint32_t>(i + 1));
    }
}

}  // namespace jfa
