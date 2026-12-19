#ifndef MARKOWITZ_FRONTIER_HPP
#define MARKOWITZ_FRONTIER_HPP

#include "matrix.hpp"
#include "qp_solver.hpp"
#include <stddef.h>
#include <stdint.h>

namespace markowitz {

static constexpr size_t MAX_FRONTIER_PTS = 24;

struct FrontierPoint {
    double target_return = 0.0;
    double realized_return = 0.0;
    double volatility = 0.0;
    double sharpe = 0.0;
    double effective_n = 0.0;
    double div_ratio = 0.0;
    double kkt_residual = 0.0;
    uint32_t iterations = 0;
    uint32_t active_count = 0;
    bool converged = false;
    double weights[MAX_ASSETS]{};
};

struct FrontierResult {
    size_t count = 0;
    double lw_shrinkage = 0.0;
    double gmv_vol = 0.0;
    double gmv_ret = 0.0;
    double max_sharpe = -1e9;
    size_t tangency_idx = 0;
    FrontierPoint points[MAX_FRONTIER_PTS]{};
};

bool trace_efficient_frontier(
    const ReturnPanel &panel,
    double max_weight,
    double risk_free_rate,
    size_t num_points,
    FrontierResult &out
);

} // namespace markowitz

#endif
