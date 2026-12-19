#include "lp.h"
#include <string.h>
#include <wasm_simd128.h>

/* ============================================================================
 * Devex Steepest-Edge Pricing (Paula Harris 1973)
 * ============================================================================ */
void devex_reset(SimplexSolver *s) {
    const int n = s->lp->n_total;
    for (int j = 0; j < n; j++) {
        s->devex_w[j] = 1.0;
        s->ref_set[j] = (s->status[j] != VAR_BASIC) ? 1 : 0;
    }
    s->devex_resets++;
}

/* Scan all non-basic variables computing reduced cost d_j = c_j - pi^T a_j
 * and selecting the variable maximizing d_j^2 / gamma_j (Devex score).
 */
int devex_price(SimplexSolver *s, int *out_dir, double *out_rc) {
    const LpModel *lp = s->lp;
    const int n = lp->n_total;
    const double *pi = s->pi;
    const double *cw = s->c_work;
    const double tol = s->dual_tol;

    int best_col = -1;
    int best_dir = 0;
    double best_score = 0.0;
    double best_rc = 0.0;

    for (int j = 0; j < n; j++) {
        uint8_t st = s->status[j];
        if (st == VAR_BASIC || st == VAR_FIXED) continue;

        /* Compute reduced cost d_j = c_j - pi^T A[:, j] */
        double dot = 0.0;
        int p0 = lp->col_ptr[j];
        int p1 = lp->col_ptr[j + 1];
        int p = p0;
        if (p1 - p0 >= 4) {
            v128_t acc = wasm_f64x2_splat(0.0);
            for (; p + 2 <= p1; p += 2) {
                v128_t va = wasm_v128_load(lp->val + p);
                v128_t vpi = wasm_f64x2_make(pi[lp->row_idx[p]], pi[lp->row_idx[p + 1]]);
                acc = wasm_f64x2_relaxed_madd(va, vpi, acc);
            }
            dot = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        }
        for (; p < p1; p++) {
            dot += lp->val[p] * pi[lp->row_idx[p]];
        }
        double rc = cw[j] - dot;

        int dir = 0;
        if (st == VAR_AT_LOWER) {
            if (rc < -tol) dir = 1;
        } else if (st == VAR_AT_UPPER) {
            if (rc > tol) dir = -1;
        } else if (st == VAR_FREE) {
            if (rc < -tol) dir = 1;
            else if (rc > tol) dir = -1;
        }

        if (dir != 0) {
            double w = s->devex_w[j];
            if (w < 1.0) w = 1.0;
            double score = (rc * rc) / w;
            if (score > best_score) {
                best_score = score;
                best_col = j;
                best_dir = dir;
                best_rc = rc;
            }
        }
    }

    *out_dir = best_dir;
    *out_rc = best_rc;
    return best_col;
}

/* Update Devex weights after basis change (enter_col replaces leave_var at leave_pos).
 * Uses BTRAN pivot row rho = B^{-T} e_p to compute tau_j = rho^T a_j / pivot
 * and updates gamma_j = max(gamma_j, tau_j^2 * gamma_q_exact).
 */
void devex_update(SimplexSolver *s, int enter_col, int leave_var, int leave_pos, double pivot) {
    const LpModel *lp = s->lp;
    const int m = lp->m;
    const int n = lp->n_total;

    /* Compute exact reference-frame norm of entering direction alpha */
    double exact_wq = s->ref_set[enter_col] ? 1.0 : 0.0;
    for (int i = 0; i < m; i++) {
        if (s->ref_set[s->basis[i]]) {
            double a = s->alpha[i];
            exact_wq += a * a;
        }
    }
    if (exact_wq < 1.0) exact_wq = 1.0;

    /* If Devex approximation drifted by > 3x, reset reference frame */
    double est_wq = s->devex_w[enter_col];
    if (est_wq < 1.0) est_wq = 1.0;
    if (exact_wq > 9.0 * est_wq || est_wq > 9.0 * exact_wq) {
        devex_reset(s);
        return;
    }

    /* Compute BTRAN pivot row: B^T rho = e_{leave_pos} */
    memset(s->rhs_tmp, 0, (size_t)m * sizeof(double));
    s->rhs_tmp[leave_pos] = 1.0;
    lu_btran(&s->lu, s->rhs_tmp, s->rho);

    double inv_piv = 1.0 / pivot;
    double scale = exact_wq * inv_piv * inv_piv;
    const double *rho = s->rho;

    for (int j = 0; j < n; j++) {
        if (s->status[j] == VAR_BASIC || s->status[j] == VAR_FIXED) continue;
        double r_dot_a = 0.0;
        int p0 = lp->col_ptr[j];
        int p1 = lp->col_ptr[j + 1];
        for (int p = p0; p < p1; p++) {
            r_dot_a += rho[lp->row_idx[p]] * lp->val[p];
        }
        double cand = scale * r_dot_a * r_dot_a;
        if (cand > s->devex_w[j]) {
            s->devex_w[j] = cand;
        }
    }

    double leave_w = scale;
    if (leave_w < 1.0) leave_w = 1.0;
    s->devex_w[leave_var] = leave_w;
    s->devex_updates++;
}

/* ============================================================================
 * Harris Two-Pass Ratio Test with Bound Flipping (Phase I & Phase II)
 *
 * Moving entering variable q in direction `enter_dir` (+1 or -1):
 *   x_q(t) = x_q + t * enter_dir
 *   x_B[i](t) = x_B[i] - t * enter_dir * alpha[i]
 * Let delta[i] = -enter_dir * alpha[i].
 *
 * Pass 1: Compute relaxed maximum step theta_max permitting feasibility
 *         slack delta_tol = feas_tol on all basic variables.
 * Pass 2: Among all basic candidates with exact ratio <= theta_max, pick
 *         the row with LARGEST |alpha[i]| for maximal pivot stability!
 *
 * Returns:
 *   >= 0 : leaving basis position p (0..m-1)
 *   -1   : entering variable bound flip (hits opposite bound first)
 *   -2   : problem is unbounded
 * ============================================================================ */
int harris_ratio_test(SimplexSolver *s, int enter_col, int enter_dir,
                      double *out_theta, int *out_to_ub) {
    const LpModel *lp = s->lp;
    const int m = lp->m;
    const double ftol = s->feas_tol;
    const double ptol = LP_PIVOT_TOL;

    /* Check entering variable's own bound span (possible bound flip) */
    double max_enter_step = LP_INF;
    if (enter_dir > 0 && lp->ub[enter_col] < LP_INF * 0.5) {
        max_enter_step = lp->ub[enter_col] - s->x[enter_col];
    } else if (enter_dir < 0 && lp->lb[enter_col] > -LP_INF * 0.5) {
        max_enter_step = s->x[enter_col] - lp->lb[enter_col];
    }

    double theta_max = max_enter_step;

    /* Pass 1: Find Harris relaxed upper step limit theta_max */
    for (int i = 0; i < m; i++) {
        double a = s->alpha[i];
        double delta = -enter_dir * a;
        if (fabs(delta) <= ptol) continue;

        int var = s->basis[i];
        double xi = s->x_basic[i];
        double li = lp->lb[var];
        double ui = lp->ub[var];

        if (s->phase == 1) {
            /* Phase I: stop at first breakpoint where slope of infeasibility changes
             * or a feasible variable leaves [li, ui] */
            if (xi < li - ftol) {
                /* Below lower bound: if moving up, hits li (becomes feasible) */
                if (delta > ptol) {
                    double t = (li - xi + ftol) / delta;
                    if (t < theta_max) theta_max = t;
                }
            } else if (xi > ui + ftol) {
                /* Above upper bound: if moving down, hits ui (becomes feasible) */
                if (delta < -ptol) {
                    double t = (xi - ui + ftol) / (-delta);
                    if (t < theta_max) theta_max = t;
                }
            } else {
                /* Currently feasible: must remain in [li - ftol, ui + ftol] */
                if (delta < -ptol && li > -LP_INF * 0.5) {
                    double t = (xi - li + ftol) / (-delta);
                    if (t < theta_max) theta_max = t;
                } else if (delta > ptol && ui < LP_INF * 0.5) {
                    double t = (ui - xi + ftol) / delta;
                    if (t < theta_max) theta_max = t;
                }
            }
        } else {
            /* Phase II: standard Harris relaxed bound */
            if (delta < -ptol && li > -LP_INF * 0.5) {
                double t = (xi - li + ftol) / (-delta);
                if (t < theta_max) theta_max = t;
            } else if (delta > ptol && ui < LP_INF * 0.5) {
                double t = (ui - xi + ftol) / delta;
                if (t < theta_max) theta_max = t;
            }
        }
    }

    if (theta_max >= LP_INF * 0.25) {
        *out_theta = 0.0;
        *out_to_ub = 0;
        return -2; /* Unbounded */
    }

    /* If entering variable's bound flip is strictly tighter than any basic hit */
    if (max_enter_step <= theta_max && max_enter_step < LP_INF * 0.25) {
        /* Still check if any basic var strictly blocks before max_enter_step */
        int blocked = 0;
        for (int i = 0; i < m; i++) {
            double delta = -enter_dir * s->alpha[i];
            if (fabs(delta) <= ptol) continue;
            int var = s->basis[i];
            double xi = s->x_basic[i];
            double li = lp->lb[var];
            double ui = lp->ub[var];
            double exact_t = LP_INF;
            if (s->phase == 1 && xi < li - ftol) {
                if (delta > ptol) exact_t = (li - xi) / delta;
            } else if (s->phase == 1 && xi > ui + ftol) {
                if (delta < -ptol) exact_t = (xi - ui) / (-delta);
            } else {
                if (delta < -ptol && li > -LP_INF * 0.5) exact_t = (xi - li) / (-delta);
                else if (delta > ptol && ui < LP_INF * 0.5) exact_t = (ui - xi) / delta;
            }
            if (exact_t < max_enter_step - ftol) {
                blocked = 1;
                break;
            }
        }
        if (!blocked) {
            *out_theta = max_enter_step;
            *out_to_ub = (enter_dir > 0) ? 1 : 0;
            return -1; /* Bound flip */
        }
    }

    /* Pass 2: Pick candidate with exact ratio <= theta_max that MAXIMIZES |alpha[i]| */
    int best_pos = -1;
    int best_to_ub = 0;
    double best_piv = 0.0;
    double best_theta = 0.0;
    int cand_count = 0;

    for (int i = 0; i < m; i++) {
        double a = s->alpha[i];
        double delta = -enter_dir * a;
        double abs_d = fabs(delta);
        if (abs_d <= ptol) continue;

        int var = s->basis[i];
        double xi = s->x_basic[i];
        double li = lp->lb[var];
        double ui = lp->ub[var];

        double exact_t = LP_INF;
        int to_ub = 0;

        if (s->phase == 1) {
            if (xi < li - ftol) {
                if (delta > ptol) {
                    exact_t = (li - xi) / delta;
                    to_ub = 0; /* hits lower bound from below */
                }
            } else if (xi > ui + ftol) {
                if (delta < -ptol) {
                    exact_t = (xi - ui) / (-delta);
                    to_ub = 1; /* hits upper bound from above */
                }
            } else {
                if (delta < -ptol && li > -LP_INF * 0.5) {
                    exact_t = (xi - li) / (-delta);
                    to_ub = 0;
                } else if (delta > ptol && ui < LP_INF * 0.5) {
                    exact_t = (ui - xi) / delta;
                    to_ub = 1;
                }
            }
        } else {
            if (delta < -ptol && li > -LP_INF * 0.5) {
                exact_t = (xi - li) / (-delta);
                to_ub = 0;
            } else if (delta > ptol && ui < LP_INF * 0.5) {
                exact_t = (ui - xi) / delta;
                to_ub = 1;
            }
        }

        if (exact_t <= theta_max) {
            cand_count++;
            if (abs_d > best_piv) {
                best_piv = abs_d;
                best_pos = i;
                best_to_ub = to_ub;
                best_theta = (exact_t > 0.0) ? exact_t : 0.0;
            }
        }
    }

    if (cand_count > 1) {
        s->harris_picks++;
    }

    if (best_pos < 0) {
        if (max_enter_step < LP_INF * 0.25) {
            *out_theta = max_enter_step;
            *out_to_ub = (enter_dir > 0) ? 1 : 0;
            return -1;
        }
        *out_theta = 0.0;
        *out_to_ub = 0;
        return -2;
    }

    *out_theta = best_theta;
    *out_to_ub = best_to_ub;
    return best_pos;
}
