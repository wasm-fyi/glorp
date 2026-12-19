#ifndef MARKOWITZ_QP_SOLVER_HPP
#define MARKOWITZ_QP_SOLVER_HPP

#include "matrix.hpp"
#include <stddef.h>
#include <stdint.h>

namespace markowitz {

enum class BoundState : uint8_t {
    Free = 0,
    AtLower = 1,
    AtUpper = 2,
};

struct QpProblem {
    const SymMatrix *cov = nullptr;
    const double *mu = nullptr;
    const double *lower = nullptr; // typically 0.0
    const double *upper = nullptr; // box cap e.g. 0.25 or 1.0
    double target_return = 0.0;
    bool enforce_target_return = false;
    double risk_aversion_inv = 0.0; // linear term -risk_aversion_inv * mu^T w
};

struct QpSolution {
    double w[MAX_ASSETS]{};
    BoundState active_bounds[MAX_ASSETS]{};
    bool ret_active = false;
    double variance = 0.0;
    double expected_return = 0.0;
    double kkt_residual = 0.0;
    uint32_t iterations = 0;
    bool converged = false;
};

/// Computes [min_ret, max_ret] achievable under sum(w)=1 and lower <= w <= upper.
bool compute_feasible_return_range(
    size_t n,
    const double *mu,
    const double *lower,
    const double *upper,
    double *min_ret_out,
    double *max_ret_out,
    double *w_min_out,
    double *w_max_out
);

/// Solves the Markowitz convex QP via primal-dual active-set method.
/// If `warm_start` is non-null and feasible, continues from that point/working-set.
bool solve_active_set_qp(
    const QpProblem &prob,
    QpSolution &sol,
    const QpSolution *warm_start = nullptr
);

} // namespace markowitz

#endif
