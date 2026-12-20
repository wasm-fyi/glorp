#ifndef MITCHELL_HPP
#define MITCHELL_HPP

#include <stdint.h>
#include <stddef.h>

struct Sample2D {
    double x;
    double y;
};

struct Sample3D {
    double x;
    double y;
    double z;
};

struct BlueNoiseStats {
    double min_nn_dist;
    double mean_nn_dist;
    double packing_ratio;
    double grid_discrepancy;
    uint64_t sample_hash;
};

BlueNoiseStats generate_mitchell_2d_toroidal(
    size_t count,
    size_t min_candidates,
    size_t max_candidates,
    size_t candidate_slope,
    bool importance_weighted,
    uint64_t seed
);

BlueNoiseStats generate_mitchell_3d_toroidal(
    size_t count,
    size_t candidates_per_step,
    uint64_t seed
);

#endif // MITCHELL_HPP
