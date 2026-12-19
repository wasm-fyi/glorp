#ifndef OPTIMIZER_HPP
#define OPTIMIZER_HPP

#include "linalg_simd.hpp"

namespace glorp::bl {

struct PortfolioAnalytics {
    double *weights;           // constrained optimal weights (n)
    double *risk_contrib;      // Euler risk contribution RC_i (n)
    double expected_return;    // w^T * E[R]
    double ex_ante_vol;        // sqrt(w^T * Sigma_BL * w)
    double tracking_error;     // sqrt((w - w_mkt)^T * Sigma_BL * (w - w_mkt))
    double sharpe_ratio;
    double info_ratio;
    double euler_residual;     // |sum(RC_i) - ex_ante_vol|
    int    iters_used;
};

void project_box_simplex(const double *v, const double *lo, const double *hi, int n, double *out);

PortfolioAnalytics optimize_constrained_mvo(
    const Matrix &sigma_bl,
    const double *er,
    const double *w_mkt,
    double delta,
    double w_min,
    double w_max,
    double turnover_l2_pen
);

} // namespace glorp::bl

#endif
