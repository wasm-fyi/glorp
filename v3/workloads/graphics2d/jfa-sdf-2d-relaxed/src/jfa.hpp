#pragma once

#include <stddef.h>
#include <stdint.h>

namespace jfa {

constexpr int GRID_W = 256;
constexpr int GRID_H = 256;
constexpr int GRID_N = GRID_W * GRID_H;
constexpr float INF_COORD = -1.0e9f;
constexpr float INF_DIST2 = 1.0e18f;

struct SeedGrid {
    float *sx;
    float *sy;
    uint32_t *id;
    int width;
    int height;
};

struct SdfScene {
    uint8_t *inside_mask;
    uint8_t *edge_channel;
    SeedGrid boundary_all;
    SeedGrid chan_seeds[3];
    SeedGrid voronoi_sites;
};

SeedGrid alloc_seed_grid(int w, int h);
void clear_seed_grid(SeedGrid &g);
void copy_seed_grid(SeedGrid &dst, const SeedGrid &src);

void build_vector_glyph_scene(SdfScene &scene);
void seed_voronoi_sites(SeedGrid &grid, uint64_t rng_seed, int count);

void run_jfa_relaxed(SeedGrid &ping, SeedGrid &pong, int extra_1_passes);
void compute_signed_distance(
    const SeedGrid &nearest,
    const uint8_t *inside_mask,
    float *out_sdf
);

uint64_t render_and_encode_sdf(
    const SdfScene &scene,
    const float *sdf_all,
    const float *sdf_r,
    const float *sdf_g,
    const float *sdf_b,
    const SeedGrid &voronoi
);

}  // namespace jfa
