#include "mkp_types.hpp"
#include <math.h>

namespace mkp {

// Computes LP relaxation bound of a 1D surrogate knapsack:
//   max sum_j p_j x_j  s.t.  sum_j s_j x_j <= cap,  x_j in [0, 1]
// plus a simple exact 1-level split bound refinement.
double compute_surrogate_bound(const MkpInstance &inst, const double *mu) {
    const int n = inst.n_vars;
    const int mp = inst.m_pad;

    double s_wt[kMaxVars]{};
    double s_cap = simd_dot_f64(mu, inst.caps, mp);
    if (s_cap < 0.0) s_cap = 0.0;

    int order[kMaxVars]{};
    double ratio[kMaxVars]{};
    double free_profit = 0.0;

    int active = 0;
    for (int j = 0; j < n; j++) {
        double w = simd_dot_f64(mu, &inst.w_col[j * mp], mp);
        if (w <= 1e-12) {
            if (inst.profits[j] > 0.0) free_profit += inst.profits[j];
            continue;
        }
        s_wt[j] = w;
        ratio[j] = inst.profits[j] / w;
        order[active++] = j;
    }

    // Insertion sort descending by profit / surrogate_weight
    for (int a = 1; a < active; a++) {
        int key = order[a];
        double kr = ratio[key];
        int b = a - 1;
        while (b >= 0 && ratio[order[b]] < kr) {
            order[b + 1] = order[b];
            b--;
        }
        order[b + 1] = key;
    }

    double rem = s_cap;
    double lp_val = free_profit;
    int split_idx = -1;
    for (int k = 0; k < active; k++) {
        int j = order[k];
        if (s_wt[j] <= rem) {
            rem -= s_wt[j];
            lp_val += inst.profits[j];
        } else {
            split_idx = k;
            break;
        }
    }

    if (split_idx < 0) return lp_val;

    // 1-item binary branching on the critical (split) variable to tighten the integer bound
    int s_var = order[split_idx];
    double frac_bound = lp_val + (rem / s_wt[s_var]) * inst.profits[s_var];

    // Branch 0: x[s_var] = 0
    double b0 = free_profit;
    double r0 = s_cap;
    for (int k = 0; k < active; k++) {
        if (k == split_idx) continue;
        int j = order[k];
        if (s_wt[j] <= r0) {
            r0 -= s_wt[j];
            b0 += inst.profits[j];
        } else {
            b0 += (r0 / s_wt[j]) * inst.profits[j];
            break;
        }
    }

    // Branch 1: x[s_var] = 1 (only if s_wt[s_var] <= s_cap)
    double b1 = -1e18;
    if (s_wt[s_var] <= s_cap) {
        double r1 = s_cap - s_wt[s_var];
        b1 = free_profit + inst.profits[s_var];
        for (int k = 0; k < active; k++) {
            if (k == split_idx) continue;
            int j = order[k];
            if (s_wt[j] <= r1) {
                r1 -= s_wt[j];
                b1 += inst.profits[j];
            } else {
                b1 += (r1 / s_wt[j]) * inst.profits[j];
                break;
            }
        }
    }

    double branch_ub = (b0 > b1) ? b0 : b1;
    // Integer objective implies floor of fractional upper bound when profits are integer
    double tightened = floor(branch_ub + 1e-9);
    return (tightened < frac_bound) ? tightened : floor(frac_bound + 1e-9);
}

void solve_lagrange_and_repair(const MkpInstance &inst, MkpResult &out, int max_iters) {
    const int n = inst.n_vars;
    const int m = inst.m_cons;
    const int mp = inst.m_pad;

    double lambda[kMaxCons]{};
    double best_lambda[kMaxCons]{};
    uint8_t lag_x[kMaxVars]{};
    uint8_t repaired_x[kMaxVars]{};
    double usage[kMaxCons]{};
    double grad[kMaxCons]{};

    // Initialize multipliers via LP-like average profit-to-weight density per constraint
    for (int i = 0; i < m; i++) {
        double sum_p = 0.0;
        double sum_w = 0.0;
        for (int j = 0; j < n; j++) {
            sum_p += inst.profits[j];
            sum_w += inst.w_col[j * mp + i];
        }
        lambda[i] = (sum_w > 1e-9) ? (sum_p / sum_w) * 0.5 : 0.0;
        best_lambda[i] = lambda[i];
    }

    out.best_primal = -1.0;
    out.best_dual = 1e30;
    out.surrogate_dual = 1e30;
    out.subgrad_iters = 0;
    out.repairs_done = 0;
    out.swaps_accepted = 0;

    // Initial greedy feasible solution at initial multipliers
    {
        for (int j = 0; j < n; j++) lag_x[j] = 1;
        double val = repair_and_improve(inst, lambda, lag_x, repaired_x, out.repairs_done, out.swaps_accepted);
        if (val > out.best_primal) {
            out.best_primal = val;
            for (int j = 0; j < n; j++) out.best_x[j] = repaired_x[j];
        }
    }

    double theta = 1.6;
    int no_improve = 0;

    for (int iter = 0; iter < max_iters; iter++) {
        out.subgrad_iters = iter + 1;

        for (int i = 0; i < mp; i++) usage[i] = 0.0;
        double reduced_sum = 0.0;

        // Solve Lagrangian subproblem: x_j = 1 iff reduced profit > 0
        for (int j = 0; j < n; j++) {
            double penalty = simd_dot_f64(lambda, &inst.w_col[j * mp], mp);
            double rc = inst.profits[j] - penalty;
            if (rc > 0.0) {
                lag_x[j] = 1;
                reduced_sum += rc;
                simd_axpy_f64(usage, &inst.w_col[j * mp], 1.0, mp);
            } else {
                lag_x[j] = 0;
            }
        }

        double dual_val = reduced_sum + simd_dot_f64(lambda, inst.caps, mp);
        if (dual_val < out.best_dual) {
            out.best_dual = dual_val;
            for (int i = 0; i < m; i++) best_lambda[i] = lambda[i];
            no_improve = 0;
        } else {
            no_improve++;
        }

        // Subgradient: g_i = b_i - sum_j w_{i,j} x_j  (wait: dL/dlambda_i = b_i - usage_i)
        // Minimizing L(lambda): step lambda <- max(0, lambda - alpha * g) = max(0, lambda + alpha * (usage - b))
        v128_t norm_acc = wasm_f64x2_splat(0.0);
        for (int i = 0; i < mp; i += 2) {
            v128_t vc = wasm_v128_load(inst.caps + i);
            v128_t vu = wasm_v128_load(usage + i);
            v128_t vg = wasm_f64x2_sub(vu, vc);
            wasm_v128_store(grad + i, vg);
            norm_acc = wasm_f64x2_add(norm_acc, wasm_f64x2_mul(vg, vg));
        }
        // Zero padded lanes
        for (int i = m; i < mp; i++) grad[i] = 0.0;
        double gnorm2 = wasm_f64x2_extract_lane(norm_acc, 0) + wasm_f64x2_extract_lane(norm_acc, 1);

        // Periodically repair Lagrangian primal and evaluate surrogate dual
        if ((iter & 7) == 0 || gnorm2 < 1e-9) {
            double val = repair_and_improve(
                inst, lambda, lag_x, repaired_x, out.repairs_done, out.swaps_accepted);
            if (val > out.best_primal) {
                out.best_primal = val;
                for (int j = 0; j < n; j++) out.best_x[j] = repaired_x[j];
            }
            double s_ub = compute_surrogate_bound(inst, lambda);
            if (s_ub < out.surrogate_dual) {
                out.surrogate_dual = s_ub;
            }
        }

        // Exact optimality check if subgradient is feasible & complementary slackness holds
        if (gnorm2 < 1e-9) {
            bool comp_slack = true;
            for (int i = 0; i < m; i++) {
                if (lambda[i] > 1e-9 && grad[i] < -1e-6) {
                    comp_slack = false;
                    break;
                }
            }
            if (comp_slack) break;
        }

        if (floor(out.best_dual + 1e-9) <= out.best_primal + 1e-9) {
            break;
        }

        if (no_improve >= 12) {
            theta *= 0.65;
            no_improve = 0;
            if (theta < 1e-4) break;
        }

        if (gnorm2 > 1e-12) {
            double gap = dual_val - out.best_primal;
            if (gap < 1.0) gap = 1.0;
            double step = theta * gap / gnorm2;
            v128_t vstep = wasm_f64x2_splat(step);
            v128_t vzero = wasm_f64x2_splat(0.0);
            for (int i = 0; i < mp; i += 2) {
                v128_t vl = wasm_v128_load(lambda + i);
                v128_t vg = wasm_v128_load(grad + i);
                v128_t vnext = wasm_f64x2_max(vzero, wasm_f64x2_add(vl, wasm_f64x2_mul(vstep, vg)));
                wasm_v128_store(lambda + i, vnext);
            }
            for (int i = m; i < mp; i++) lambda[i] = 0.0;
        }
    }

    // Final surrogate bound using best Lagrangian multipliers
    double s_ub = compute_surrogate_bound(inst, best_lambda);
    if (s_ub < out.surrogate_dual) out.surrogate_dual = s_ub;
    for (int i = 0; i < m; i++) out.best_lambda[i] = best_lambda[i];
}

} // namespace mkp
