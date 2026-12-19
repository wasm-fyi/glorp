#pragma once

#include "delaunay.hpp"
#include <stdint.h>

struct DensityGrid {
    static constexpr int32_t W = 96;
    static constexpr int32_t H = 96;
    float* values;

    void init_scene(int scene_id);
    float sample_nearest(int32_t x, int32_t y) const;
};

struct LloydStats {
    double total_energy;
    double total_displacement;
    double total_cell_area;
};

void init_stipple_sites(const DensityGrid& grid, Vec2* sites, int32_t n_sites, uint64_t seed);
LloydStats lloyd_relax_step(const DensityGrid& grid, DelaunayMesh& mesh, Vec2* sites, int32_t n_sites);
