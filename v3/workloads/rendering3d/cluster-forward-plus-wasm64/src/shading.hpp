#pragma once

#include "cluster_grid.hpp"

struct ShadeOutput {
    uint8_t* rgb;
    uint32_t width;
    uint32_t height;
    uint32_t shaded_pixels;
    uint64_t light_evals;
    double total_luminance;
};

ShadeOutput render_clustered_forward(
    const Camera& cam,
    const ClusterGrid& grid,
    const Light* lights,
    uint32_t width,
    uint32_t height
);
