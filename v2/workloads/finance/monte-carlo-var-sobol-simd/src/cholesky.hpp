#pragma once

#include "sobol_simd.hpp"

namespace glorp::qmc {

constexpr int NUM_ASSETS = SOBOL_DIMS;

struct CholeskyMatrix {
    double corr[NUM_ASSETS][NUM_ASSETS];
    double L_f64[NUM_ASSETS][NUM_ASSETS];
    float L_f32[NUM_ASSETS][NUM_ASSETS];
    double max_recon_err;
};

void build_asset_correlation(bool crisis_regime, CholeskyMatrix &out);
bool factorize_cholesky(CholeskyMatrix &mat);

// Correlate 4-lane standard normals Z[NUM_ASSETS][4] -> X[NUM_ASSETS][4] via SIMD128 L * Z
void correlate_normals_4x(const CholeskyMatrix &mat, const float *z_in, float *x_out);

} // namespace glorp::qmc
