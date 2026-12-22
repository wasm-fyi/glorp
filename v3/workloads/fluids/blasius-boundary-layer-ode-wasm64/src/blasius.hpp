#ifndef BLASIUS_HPP
#define BLASIUS_HPP

#include <stdint.h>

struct SimilarityState {
    double f;
    double fp;
    double fpp;
};

struct BoundaryLayerResult {
    double wall_shear_fpp0;
    double displacement_thick;
    double momentum_thick;
    double shape_factor;
    double residual;
    uint32_t iterations;
};

BoundaryLayerResult solve_blasius_rk4(
    double eta_max,
    uint32_t steps,
    double *profile_f,
    double *profile_fp,
    double *profile_fpp
);

bool solve_falkner_skan_rk4(
    double beta,
    double eta_max,
    uint32_t steps,
    double lower_shear,
    double upper_shear,
    double &wall_shear
);

#endif
