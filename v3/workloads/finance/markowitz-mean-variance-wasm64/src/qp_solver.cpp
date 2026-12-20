#include "qp_solver.hpp"
#include <math.h>
#include <string.h>

namespace markowitz {

static void sort_indices_by_mu(size_t n, const double *mu, size_t *order, bool ascending) {
    for (size_t i = 0; i < n; ++i) order[i] = i;
    for (size_t i = 1; i < n; ++i) {
        size_t key = order[i];
        size_t j = i;
        while (j > 0) {
            bool swap_cond = ascending ? (mu[order[j - 1]] > mu[key]) : (mu[order[j - 1]] < mu[key]);
            if (!swap_cond) break;
            order[j] = order[j - 1];
            --j;
        }
        order[j] = key;
    }
}

static bool build_extreme_portfolio(
    size_t n,
    const double *mu,
    const double *lower,
    const double *upper,
    bool ascending,
    double *w_out
) {
    size_t order[MAX_ASSETS];
    sort_indices_by_mu(n, mu, order, ascending);

    double rem = 1.0;
    for (size_t i = 0; i < n; ++i) {
        w_out[i] = lower[i];
        rem -= lower[i];
    }
    if (rem < -1e-12) return false;
    if (rem < 0.0) rem = 0.0;

    for (size_t k = 0; k < n && rem > 1e-15; ++k) {
        size_t idx = order[k];
        double cap = upper[idx] - w_out[idx];
        if (cap > 0.0) {
            double add = (rem < cap) ? rem : cap;
            w_out[idx] += add;
            rem -= add;
        }
    }
    return fabs(rem) <= 1e-10;
}

bool compute_feasible_return_range(
    size_t n,
    const double *mu,
    const double *lower,
    const double *upper,
    double *min_ret_out,
    double *max_ret_out,
    double *w_min_out,
    double *w_max_out
) {
    double w_lo[MAX_ASSETS], w_hi[MAX_ASSETS];
    if (!build_extreme_portfolio(n, mu, lower, upper, true, w_lo)) return false;
    if (!build_extreme_portfolio(n, mu, lower, upper, false, w_hi)) return false;

    *min_ret_out = dot(mu, w_lo, n);
    *max_ret_out = dot(mu, w_hi, n);
    if (w_min_out) memcpy(w_min_out, w_lo, n * sizeof(double));
    if (w_max_out) memcpy(w_max_out, w_hi, n * sizeof(double));
    return true;
}

static bool init_feasible_point(const QpProblem &prob, QpSolution &sol) {
    const size_t n = prob.cov->n;
    double r_min = 0.0, r_max = 0.0;
    double w_lo[MAX_ASSETS], w_hi[MAX_ASSETS];
    if (!compute_feasible_return_range(n, prob.mu, prob.lower, prob.upper, &r_min, &r_max, w_lo, w_hi)) {
        return false;
    }

    if (!prob.enforce_target_return) {
        // Equal-weight interior point clamped/water-filled within [lower, upper]
        double rem = 1.0;
        for (size_t i = 0; i < n; ++i) {
            sol.w[i] = prob.lower[i];
            rem -= prob.lower[i];
        }
        bool active[MAX_ASSETS]{};
        for (int pass = 0; pass < 8 && rem > 1e-14; ++pass) {
            size_t cnt = 0;
            for (size_t i = 0; i < n; ++i) {
                if (!active[i]) ++cnt;
            }
            if (cnt == 0) break;
            double share = rem / static_cast<double>(cnt);
            double next_rem = 0.0;
            for (size_t i = 0; i < n; ++i) {
                if (active[i]) continue;
                double room = prob.upper[i] - sol.w[i];
                if (share >= room) {
                    sol.w[i] = prob.upper[i];
                    next_rem += (share - room);
                    active[i] = true;
                } else {
                    sol.w[i] += share;
                }
            }
            rem = next_rem;
        }
        sol.ret_active = false;
    } else {
        double target = prob.target_return;
        if (target < r_min) target = r_min;
        if (target > r_max) target = r_max;
        double span = r_max - r_min;
        double theta = (span > 1e-14) ? (target - r_min) / span : 0.5;
        if (theta < 0.0) theta = 0.0;
        if (theta > 1.0) theta = 1.0;
        for (size_t i = 0; i < n; ++i) {
            sol.w[i] = (1.0 - theta) * w_lo[i] + theta * w_hi[i];
        }
        sol.ret_active = true;
    }

    for (size_t i = 0; i < n; ++i) {
        if (sol.w[i] <= prob.lower[i] + 1e-12) {
            sol.w[i] = prob.lower[i];
            sol.active_bounds[i] = BoundState::AtLower;
        } else if (sol.w[i] >= prob.upper[i] - 1e-12) {
            sol.w[i] = prob.upper[i];
            sol.active_bounds[i] = BoundState::AtUpper;
        } else {
            sol.active_bounds[i] = BoundState::Free;
        }
    }
    return true;
}

static void compute_kkt_multipliers_and_residual(
    const QpProblem &prob,
    const QpSolution &sol,
    const double *g,
    double nu_eq,
    double lam_ret,
    double *worst_violation,
    int *drop_kind, // 0 = none, 1 = bound i, 2 = ret_active
    size_t *drop_idx,
    double *kkt_res_out
) {
    const size_t n = prob.cov->n;
    double worst = 0.0;
    int best_kind = 0;
    size_t best_idx = 0;
    double max_res = fabs(dot(sol.w, sol.w, 0)); // 0
    double sum_w = 0.0;
    for (size_t i = 0; i < n; ++i) sum_w += sol.w[i];
    max_res = fabs(sum_w - 1.0);

    for (size_t i = 0; i < n; ++i) {
        double stationarity = g[i] - nu_eq - (sol.ret_active ? lam_ret * prob.mu[i] : 0.0);
        if (sol.active_bounds[i] == BoundState::Free) {
            if (fabs(stationarity) > max_res) max_res = fabs(stationarity);
        } else if (sol.active_bounds[i] == BoundState::AtLower) {
            double lam_lo = stationarity;
            if (lam_lo < -1e-10 && lam_lo < worst) {
                worst = lam_lo;
                best_kind = 1;
                best_idx = i;
            }
            if (lam_lo < 0.0 && -lam_lo > max_res) max_res = -lam_lo;
        } else {
            double lam_hi = -stationarity;
            if (lam_hi < -1e-10 && lam_hi < worst) {
                worst = lam_hi;
                best_kind = 1;
                best_idx = i;
            }
            if (lam_hi < 0.0 && -lam_hi > max_res) max_res = -lam_hi;
        }
    }

    if (prob.enforce_target_return) {
        double ret_gap = dot(prob.mu, sol.w, n) - prob.target_return;
        if (ret_gap < -1e-9 && -ret_gap > max_res) max_res = -ret_gap;
        if (sol.ret_active) {
            if (lam_ret < -1e-10 && lam_ret < worst) {
                worst = lam_ret;
                best_kind = 2;
                best_idx = 0;
            }
            if (lam_ret < 0.0 && -lam_ret > max_res) max_res = -lam_ret;
        }
    }

    *worst_violation = worst;
    *drop_kind = best_kind;
    *drop_idx = best_idx;
    *kkt_res_out = max_res;
}

bool solve_active_set_qp(
    const QpProblem &prob,
    QpSolution &sol,
    const QpSolution *warm_start
) {
    const size_t n = prob.cov->n;
    if (n == 0 || n > MAX_ASSETS) return false;

    bool initialized = false;
    if (warm_start != nullptr) {
        // Verify warm start feasibility
        double sum_w = 0.0;
        bool ok = true;
        for (size_t i = 0; i < n; ++i) {
            sum_w += warm_start->w[i];
            if (warm_start->w[i] < prob.lower[i] - 1e-10 || warm_start->w[i] > prob.upper[i] + 1e-10) {
                ok = false;
                break;
            }
        }
        if (ok && fabs(sum_w - 1.0) <= 1e-9) {
            if (!prob.enforce_target_return || dot(prob.mu, warm_start->w, n) >= prob.target_return - 1e-10) {
                sol = *warm_start;
                if (!prob.enforce_target_return) sol.ret_active = false;
                initialized = true;
            }
        }
    }

    if (!initialized && !init_feasible_point(prob, sol)) {
        return false;
    }

    double g[MAX_ASSETS];
    double p[MAX_ASSETS];
    double K[MAX_KKT * MAX_KKT];
    double rhs[MAX_KKT];
    double kkt_sol[MAX_KKT];

    double last_nu_eq = 0.0;
    double last_lam_ret = 0.0;
    sol.iterations = 0;
    sol.converged = false;

    const uint32_t max_iters = static_cast<uint32_t>(n * 16 + 64);
    for (uint32_t iter = 0; iter < max_iters; ++iter) {
        sol.iterations = iter + 1;

        // Compute gradient g = Sigma * w - risk_aversion_inv * mu
        matvec(*prob.cov, sol.w, g);
        if (prob.risk_aversion_inv != 0.0) {
            for (size_t i = 0; i < n; ++i) {
                g[i] -= prob.risk_aversion_inv * prob.mu[i];
            }
        }

        // Collect free indices
        size_t free_idx[MAX_ASSETS];
        size_t nf = 0;
        for (size_t i = 0; i < n; ++i) {
            if (sol.active_bounds[i] == BoundState::Free) {
                free_idx[nf++] = i;
            }
        }

        memset(p, 0, sizeof(double) * n);
        bool step_zero = (nf == 0);

        if (!step_zero) {
            // Equality rows: sum_{F} p_i = 0, and optionally sum_{F} mu_i * p_i = 0
            size_t neq = sol.ret_active ? 2 : 1;
            if (nf <= neq) {
                // Check if return constraint makes subproblem zero-dimensional
                if (sol.ret_active && nf == 2) {
                    if (fabs(prob.mu[free_idx[0]] - prob.mu[free_idx[1]]) < 1e-13) {
                        neq = 1; // collinear
                    } else {
                        step_zero = true;
                    }
                } else if (nf == 1) {
                    step_zero = true;
                }
            }

            if (!step_zero) {
                size_t m = nf + neq;
                memset(K, 0, sizeof(double) * m * m);
                memset(rhs, 0, sizeof(double) * m);

                for (size_t a = 0; a < nf; ++a) {
                    size_t ia = free_idx[a];
                    rhs[a] = -g[ia];
                    for (size_t b = 0; b < nf; ++b) {
                        size_t ib = free_idx[b];
                        K[a * m + b] = prob.cov->at(ia, ib);
                    }
                    // -nu_eq * 1_F
                    K[a * m + nf] = -1.0;
                    K[nf * m + a] = 1.0;
                    if (neq == 2) {
                        // -lam_ret * mu_F
                        K[a * m + nf + 1] = -prob.mu[ia];
                        K[(nf + 1) * m + a] = prob.mu[ia];
                    }
                }

                if (solve_linear_system(m, K, rhs, kkt_sol)) {
                    for (size_t a = 0; a < nf; ++a) {
                        p[free_idx[a]] = kkt_sol[a];
                    }
                    last_nu_eq = kkt_sol[nf];
                    last_lam_ret = (neq == 2) ? kkt_sol[nf + 1] : 0.0;
                } else {
                    // Fallback: drop ret_active collinearity if neq == 2, else step_zero
                    if (neq == 2) {
                        size_t m1 = nf + 1;
                        memset(K, 0, sizeof(double) * m1 * m1);
                        memset(rhs, 0, sizeof(double) * m1);
                        for (size_t a = 0; a < nf; ++a) {
                            size_t ia = free_idx[a];
                            rhs[a] = -g[ia];
                            for (size_t b = 0; b < nf; ++b) {
                                K[a * m1 + b] = prob.cov->at(ia, free_idx[b]);
                            }
                            K[a * m1 + nf] = -1.0;
                            K[nf * m1 + a] = 1.0;
                        }
                        if (solve_linear_system(m1, K, rhs, kkt_sol)) {
                            for (size_t a = 0; a < nf; ++a) p[free_idx[a]] = kkt_sol[a];
                            last_nu_eq = kkt_sol[nf];
                            last_lam_ret = 0.0;
                        } else {
                            step_zero = true;
                        }
                    } else {
                        step_zero = true;
                    }
                }
            }
        }

        double max_p = 0.0;
        for (size_t i = 0; i < n; ++i) {
            double ap = fabs(p[i]);
            if (ap > max_p) max_p = ap;
        }

        if (step_zero || max_p < 1e-11) {
            // Estimate dual multipliers if nf == 0 or step_zero
            if (nf == 0) {
                // Pick anchor active asset to define nu_eq
                last_nu_eq = g[0];
                last_lam_ret = 0.0;
            } else if (step_zero && nf == 1) {
                size_t i0 = free_idx[0];
                last_nu_eq = g[i0] - (sol.ret_active ? last_lam_ret * prob.mu[i0] : 0.0);
            } else if (step_zero && sol.ret_active && nf == 2) {
                size_t i0 = free_idx[0], i1 = free_idx[1];
                double dmu = prob.mu[i1] - prob.mu[i0];
                if (fabs(dmu) > 1e-13) {
                    last_lam_ret = (g[i1] - g[i0]) / dmu;
                    last_nu_eq = g[i0] - last_lam_ret * prob.mu[i0];
                }
            }

            double worst_viol = 0.0, kkt_res = 0.0;
            int drop_kind = 0;
            size_t drop_idx = 0;
            compute_kkt_multipliers_and_residual(
                prob, sol, g, last_nu_eq, last_lam_ret,
                &worst_viol, &drop_kind, &drop_idx, &kkt_res
            );
            sol.kkt_residual = kkt_res;

            if (drop_kind == 0) {
                sol.converged = true;
                break;
            } else if (drop_kind == 1) {
                sol.active_bounds[drop_idx] = BoundState::Free;
            } else {
                sol.ret_active = false;
            }
            continue;
        }

        // Line search to nearest blocking inequality constraint
        double alpha = 1.0;
        int block_kind = 0; // 1 = lower, 2 = upper, 3 = return
        size_t block_idx = 0;

        for (size_t a = 0; a < nf; ++a) {
            size_t i = free_idx[a];
            if (p[i] < -1e-13) {
                double dist = (prob.lower[i] - sol.w[i]) / p[i];
                if (dist < alpha) {
                    alpha = dist < 0.0 ? 0.0 : dist;
                    block_kind = 1;
                    block_idx = i;
                }
            } else if (p[i] > 1e-13) {
                double dist = (prob.upper[i] - sol.w[i]) / p[i];
                if (dist < alpha) {
                    alpha = dist < 0.0 ? 0.0 : dist;
                    block_kind = 2;
                    block_idx = i;
                }
            }
        }

        if (prob.enforce_target_return && !sol.ret_active) {
            double mp = dot(prob.mu, p, n);
            if (mp < -1e-13) {
                double cur_r = dot(prob.mu, sol.w, n);
                double dist = (prob.target_return - cur_r) / mp;
                if (dist < alpha) {
                    alpha = dist < 0.0 ? 0.0 : dist;
                    block_kind = 3;
                }
            }
        }

        for (size_t i = 0; i < n; ++i) {
            sol.w[i] += alpha * p[i];
            if (sol.w[i] < prob.lower[i]) sol.w[i] = prob.lower[i];
            if (sol.w[i] > prob.upper[i]) sol.w[i] = prob.upper[i];
        }

        if (block_kind == 1) {
            sol.w[block_idx] = prob.lower[block_idx];
            sol.active_bounds[block_idx] = BoundState::AtLower;
        } else if (block_kind == 2) {
            sol.w[block_idx] = prob.upper[block_idx];
            sol.active_bounds[block_idx] = BoundState::AtUpper;
        } else if (block_kind == 3) {
            sol.ret_active = true;
        }
    }

    sol.variance = quad_form(*prob.cov, sol.w);
    sol.expected_return = dot(prob.mu, sol.w, n);
    return sol.converged;
}

} // namespace markowitz
