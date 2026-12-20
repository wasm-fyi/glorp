#ifndef TPS_HPP
#define TPS_HPP

#include <stdint.h>
#include <stddef.h>

namespace tps {

struct Site {
    double x;
    double y;
    double z;
};

struct TpsModel {
    int32_t n;
    int32_t stride; /* padded even stride for SIMD128 */
    double *sx;
    double *sy;
    double *weights; /* length n (RBF weights w_0..w_{n-1}) */
    double poly[3];  /* affine polynomial tail: a0 + a1*x + a2*y */
    double bending_energy;
    double solve_residual_inf;
};

/* linalg.cpp: Dense LU with partial pivoting and Wasm SIMD128 row elimination */
bool lu_solve_simd(double *A, double *b, double *x, int32_t dim, int32_t stride);
double verify_residual_inf(const double *A_orig, const double *x, const double *b_orig, int32_t dim, int32_t stride);

/* tps.cpp: Thin-plate spline assembly, solve, and grid evaluation */
TpsModel fit_tps(const Site *sites, int32_t n, double regularization_lambda);
double eval_tps_point(const TpsModel &model, double qx, double qy);
void eval_tps_grid(const TpsModel &model, int32_t gx, int32_t gy, double x0, double x1, double y0, double y1, double *out_dem);

} // namespace tps

#endif
