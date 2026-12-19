#ifndef BLACK_LITTERMAN_HPP
#define BLACK_LITTERMAN_HPP

#include "linalg_simd.hpp"

namespace glorp::bl {

struct ViewSet {
    int k;        // number of views
    int n;        // number of assets
    Matrix P;     // k x n pick matrix
    double *Q;    // k view expected excess returns
    double *conf; // k confidence levels in (0, 1)
};

struct BLResult {
    bool ok;
    double *pi;               // equilibrium prior returns (n)
    double *er_posterior;     // precision-form posterior returns (n)
    double *er_canonical;     // Woodbury canonical posterior returns (n)
    double *w_unconstrained;  // unconstrained MVO weights from BL posterior (n)
    double *omega_diag;       // calibrated view uncertainty diagonal (k)
    Matrix sigma_bl;          // posterior asset covariance (n x n)
    double max_formula_diff;  // max |er_posterior - er_canonical|
};

Matrix build_factor_covariance(const Matrix &B, const Matrix &F_cov, const double *idio_var);

BLResult solve_black_litterman(
    const Matrix &sigma,
    const double *w_mkt,
    double delta,
    double tau,
    const ViewSet &views,
    bool idzorek_confidence
);

} // namespace glorp::bl

#endif
