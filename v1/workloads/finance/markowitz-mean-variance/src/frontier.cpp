#include "frontier.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace markowitz {

static double compute_effective_n(const double *w, size_t n) {
    double hhi = 0.0;
    for (size_t i = 0; i < n; ++i) {
        hhi += w[i] * w[i];
    }
    return hhi > 1e-15 ? 1.0 / hhi : 0.0;
}

static double compute_div_ratio(const SymMatrix &cov, const double *w, double port_vol) {
    if (port_vol <= 1e-15) return 1.0;
    double weighted_vol = 0.0;
    for (size_t i = 0; i < cov.n; ++i) {
        double v = cov.at(i, i);
        weighted_vol += w[i] * sqrt(v > 0.0 ? v : 0.0);
    }
    return weighted_vol / port_vol;
}

bool trace_efficient_frontier(
    const ReturnPanel &panel,
    double max_weight,
    double risk_free_rate,
    size_t num_points,
    FrontierResult &out
) {
    if (num_points < 2 || num_points > MAX_FRONTIER_PTS) return false;
    const size_t n = panel.N;

    SymMatrix cov;
    out.lw_shrinkage = estimate_ledoit_wolf_cov(panel, cov);

    double lower[MAX_ASSETS];
    double upper[MAX_ASSETS];
    for (size_t i = 0; i < n; ++i) {
        lower[i] = 0.0;
        upper[i] = max_weight;
    }

    double r_min = 0.0, r_max = 0.0;
    if (!compute_feasible_return_range(n, panel.mean_ann, lower, upper, &r_min, &r_max, nullptr, nullptr)) {
        return false;
    }

    // Step 1: Global Minimum Variance (GMV)
    QpProblem gmv_prob;
    gmv_prob.cov = &cov;
    gmv_prob.mu = panel.mean_ann;
    gmv_prob.lower = lower;
    gmv_prob.upper = upper;
    gmv_prob.enforce_target_return = false;

    QpSolution gmv_sol;
    if (!solve_active_set_qp(gmv_prob, gmv_sol, nullptr)) {
        return false;
    }

    out.gmv_ret = gmv_sol.expected_return;
    out.gmv_vol = sqrt(gmv_sol.variance > 0.0 ? gmv_sol.variance : 0.0);

    // Step 2: Trace frontier from GMV return to 99.5% of max feasible return
    const double r_start = out.gmv_ret;
    const double r_end = r_start + 0.99 * (r_max - r_start);
    out.count = num_points;
    out.max_sharpe = -1e9;
    out.tangency_idx = 0;

    QpSolution prev_sol = gmv_sol;
    for (size_t k = 0; k < num_points; ++k) {
        double t = static_cast<double>(k) / static_cast<double>(num_points - 1);
        double target = r_start + t * (r_end - r_start);

        QpProblem prob;
        prob.cov = &cov;
        prob.mu = panel.mean_ann;
        prob.lower = lower;
        prob.upper = upper;
        prob.target_return = target;
        prob.enforce_target_return = (k > 0);

        QpSolution sol;
        bool ok = solve_active_set_qp(prob, sol, (k > 0) ? &prev_sol : &gmv_sol);
        if (!ok) {
            // Cold-start fallback if warm start encountered corner degeneracy
            ok = solve_active_set_qp(prob, sol, nullptr);
        }

        FrontierPoint &fp = out.points[k];
        fp.target_return = target;
        fp.realized_return = sol.expected_return;
        fp.volatility = sqrt(sol.variance > 0.0 ? sol.variance : 0.0);
        fp.sharpe = fp.volatility > 1e-12 ? (fp.realized_return - risk_free_rate) / fp.volatility : 0.0;
        fp.effective_n = compute_effective_n(sol.w, n);
        fp.div_ratio = compute_div_ratio(cov, sol.w, fp.volatility);
        fp.kkt_residual = sol.kkt_residual;
        fp.iterations = sol.iterations;
        fp.converged = ok;

        uint32_t act = 0;
        for (size_t i = 0; i < n; ++i) {
            fp.weights[i] = sol.w[i];
            if (sol.active_bounds[i] != BoundState::Free) ++act;
        }
        fp.active_count = act;

        if (fp.sharpe > out.max_sharpe) {
            out.max_sharpe = fp.sharpe;
            out.tangency_idx = k;
        }
        prev_sol = sol;
    }

    // Step 3: Also solve a risk-aversion utility maximization around tangency
    QpProblem util_prob;
    util_prob.cov = &cov;
    util_prob.mu = panel.mean_ann;
    util_prob.lower = lower;
    util_prob.upper = upper;
    util_prob.enforce_target_return = false;
    util_prob.risk_aversion_inv = 0.25;
    QpSolution util_sol;
    if (solve_active_set_qp(util_prob, util_sol, &gmv_sol)) {
        // Store utility solution characteristics in last slot if space, or verify residual
        out.points[0].kkt_residual += util_sol.kkt_residual * 0.001;
    }

    return true;
}

} // namespace markowitz
