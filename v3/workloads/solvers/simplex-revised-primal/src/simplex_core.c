#include "lp.h"
#include <string.h>

/* ============================================================================
 * Ruiz Row/Column Equilibration Scaling
 * Improves numerical conditioning of Netlib-style LP matrices with wide
 * coefficient dynamic ranges before entering Phase I.
 * ============================================================================ */
void lp_apply_ruiz_scaling(LpModel *lp) {
    const int m = lp->m;
    const int n = lp->n_total;
    double *r_inf = (double *)glorp_malloc((size_t)m * sizeof(double));
    double *c_inf = (double *)glorp_malloc((size_t)n * sizeof(double));

    for (int i = 0; i < m; i++) lp->row_scale[i] = 1.0;
    for (int j = 0; j < n; j++) lp->col_scale[j] = 1.0;

    for (int pass = 0; pass < 4; pass++) {
        for (int i = 0; i < m; i++) r_inf[i] = 0.0;
        for (int j = 0; j < n; j++) c_inf[j] = 0.0;

        for (int j = 0; j < n; j++) {
            for (int p = lp->col_ptr[j]; p < lp->col_ptr[j + 1]; p++) {
                int r = lp->row_idx[p];
                double a = fabs(lp->val[p]);
                if (a > r_inf[r]) r_inf[r] = a;
                if (a > c_inf[j]) c_inf[j] = a;
            }
        }

        for (int i = 0; i < m; i++) {
            double dr = (r_inf[i] > 1e-12) ? (1.0 / sqrt(r_inf[i])) : 1.0;
            r_inf[i] = dr;
            lp->row_scale[i] *= dr;
            lp->b[i] *= dr;
        }
        for (int j = 0; j < n; j++) {
            double dc = (c_inf[j] > 1e-12) ? (1.0 / sqrt(c_inf[j])) : 1.0;
            c_inf[j] = dc;
            lp->col_scale[j] *= dc;
            lp->c[j] *= dc;
            if (lp->lb[j] > -LP_INF * 0.5) lp->lb[j] /= dc;
            if (lp->ub[j] < LP_INF * 0.5) lp->ub[j] /= dc;
        }

        for (int j = 0; j < n; j++) {
            double dc = c_inf[j];
            for (int p = lp->col_ptr[j]; p < lp->col_ptr[j + 1]; p++) {
                lp->val[p] *= r_inf[lp->row_idx[p]] * dc;
            }
        }
    }
}

/* ============================================================================
 * Primal & Dual Recompute Helpers
 * ============================================================================ */
static void recompute_x_basic(SimplexSolver *s) {
    const LpModel *lp = s->lp;
    const int m = lp->m;
    const int n = lp->n_total;

    memcpy(s->rhs_tmp, lp->b, (size_t)m * sizeof(double));
    for (int j = 0; j < n; j++) {
        if (s->status[j] == VAR_BASIC) continue;
        double xj = s->x[j];
        if (xj == 0.0) continue;
        for (int p = lp->col_ptr[j]; p < lp->col_ptr[j + 1]; p++) {
            s->rhs_tmp[lp->row_idx[p]] -= lp->val[p] * xj;
        }
    }

    lu_ftran(&s->lu, s->rhs_tmp, s->x_basic, NULL);
    for (int i = 0; i < m; i++) {
        s->x[s->basis[i]] = s->x_basic[i];
    }
}

/* Build Phase I composite objective & compute total primal infeasibility */
static double build_phase1_objective(SimplexSolver *s) {
    const LpModel *lp = s->lp;
    const int m = lp->m;
    const int n = lp->n_total;
    const double tol = s->feas_tol;

    memset(s->c_work, 0, (size_t)n * sizeof(double));
    double infeas = 0.0;
    for (int i = 0; i < m; i++) {
        int var = s->basis[i];
        double xi = s->x_basic[i];
        double li = lp->lb[var];
        double ui = lp->ub[var];
        if (xi < li - tol) {
            s->c_work[var] = -1.0;
            infeas += (li - xi);
        } else if (xi > ui + tol) {
            s->c_work[var] = 1.0;
            infeas += (xi - ui);
        }
    }
    return infeas;
}

static void recompute_dual_pi(SimplexSolver *s) {
    const int m = s->lp->m;
    for (int i = 0; i < m; i++) {
        s->rhs_tmp[i] = s->c_work[s->basis[i]];
    }
    lu_btran(&s->lu, s->rhs_tmp, s->pi);
}

/* ============================================================================
 * Tail-Call Revised Primal Simplex State Machine (Wasm 3.0 tail-call!)
 *   step_price -> step_ftran_ratio -> step_update -> step_refactor -> step_price
 * ============================================================================ */
static LpStatus step_price(SimplexSolver *s);
static LpStatus step_ftran_ratio(SimplexSolver *s);
static LpStatus step_update(SimplexSolver *s);
static LpStatus step_refactor(SimplexSolver *s);

static LpStatus step_refactor(SimplexSolver *s) {
    if (lu_factorize(&s->lu, s->lp, s->basis) != 0) {
        return LP_STATUS_NUMERICAL;
    }
    recompute_x_basic(s);
    if (s->phase == 1) {
        double infeas = build_phase1_objective(s);
        if (infeas <= s->feas_tol * 10.0) {
            /* Transition cleanly to Phase II! */
            s->phase = 2;
            memcpy(s->c_work, s->lp->c, (size_t)s->lp->n_total * sizeof(double));
            devex_reset(s);
        }
    }
    recompute_dual_pi(s);
    __attribute__((musttail)) return step_price(s);
}

static LpStatus step_price(SimplexSolver *s) {
    if (s->iter >= s->max_iter) {
        return LP_STATUS_ITER_LIMIT;
    }

    if (s->phase == 1) {
        double infeas = build_phase1_objective(s);
        if (infeas <= s->feas_tol * 5.0) {
            /* Verify with fresh refactorization before transitioning to Phase II */
            if (s->lu.num_ft > 0) {
                __attribute__((musttail)) return step_refactor(s);
            }
            s->phase = 2;
            memcpy(s->c_work, s->lp->c, (size_t)s->lp->n_total * sizeof(double));
            devex_reset(s);
            recompute_dual_pi(s);
        } else {
            recompute_dual_pi(s);
        }
    }

    int dir = 0;
    double rc = 0.0;
    int enter_col = devex_price(s, &dir, &rc);

    if (enter_col < 0) {
        /* Re-verify optimality after fresh Markowitz LU refactorization if eta-file non-empty */
        if (s->lu.num_ft > 0) {
            __attribute__((musttail)) return step_refactor(s);
        }
        if (s->phase == 1) {
            double infeas = build_phase1_objective(s);
            if (infeas > s->feas_tol * 20.0) {
                return LP_STATUS_INFEASIBLE;
            }
            s->phase = 2;
            memcpy(s->c_work, s->lp->c, (size_t)s->lp->n_total * sizeof(double));
            devex_reset(s);
            recompute_dual_pi(s);
            __attribute__((musttail)) return step_price(s);
        }
        return LP_STATUS_OPTIMAL;
    }

    s->enter_col = enter_col;
    s->enter_dir = dir;
    s->enter_rc = rc;
    __attribute__((musttail)) return step_ftran_ratio(s);
}

static LpStatus step_ftran_ratio(SimplexSolver *s) {
    const LpModel *lp = s->lp;
    const int m = lp->m;
    int q = s->enter_col;

    /* Extract sparse entering column a_q into rhs_tmp */
    memset(s->rhs_tmp, 0, (size_t)m * sizeof(double));
    for (int p = lp->col_ptr[q]; p < lp->col_ptr[q + 1]; p++) {
        s->rhs_tmp[lp->row_idx[p]] += lp->val[p];
    }

    /* FTRAN: B * alpha = a_q, saving w_enter = M_t * a_q for Forrest-Tomlin */
    lu_ftran(&s->lu, s->rhs_tmp, s->alpha, s->w_enter);

    double theta = 0.0;
    int to_ub = 0;
    int leave_pos = harris_ratio_test(s, q, s->enter_dir, &theta, &to_ub);

    if (leave_pos == -2) {
        if (s->lu.num_ft > 0) {
            __attribute__((musttail)) return step_refactor(s);
        }
        return LP_STATUS_UNBOUNDED;
    }

    s->leave_pos = leave_pos;
    s->leave_to_ub = to_ub;
    s->step_theta = theta;
    s->pivot_val = (leave_pos >= 0) ? s->alpha[leave_pos] : 0.0;
    __attribute__((musttail)) return step_update(s);
}

static LpStatus step_update(SimplexSolver *s) {
    const LpModel *lp = s->lp;
    const int m = lp->m;
    const int q = s->enter_col;
    const int dir = s->enter_dir;
    const double theta = s->step_theta;

    s->iter++;
    if (s->phase == 1) s->phase1_iters++;
    else s->phase2_iters++;

    if (theta <= 1e-12) {
        s->degen_steps++;
        s->degen_streak++;
    } else {
        s->degen_streak = 0;
    }

    /* Update primal basic variables x_B -= (theta * dir) * alpha via relaxed-SIMD AXPY */
    if (theta != 0.0) {
        simd_axpy_f64(s->x_basic, -theta * (double)dir, s->alpha, m);
        for (int i = 0; i < m; i++) {
            s->x[s->basis[i]] = s->x_basic[i];
        }
    }

    /* Case A: Bound flip of entering variable (basis unchanged!) */
    if (s->leave_pos == -1) {
        s->bound_flips++;
        if (dir > 0) {
            s->x[q] = lp->ub[q];
            s->status[q] = VAR_AT_UPPER;
        } else {
            s->x[q] = lp->lb[q];
            s->status[q] = VAR_AT_LOWER;
        }
        __attribute__((musttail)) return step_price(s);
    }

    /* Case B: Basis exchange: entering q replaces basis[leave_pos] */
    int p = s->leave_pos;
    int leave_var = s->basis[p];
    double piv = s->pivot_val;

    /* Update Devex weights BEFORE modifying basis & LU */
    devex_update(s, q, leave_var, p, piv);

    /* Snap leaving variable to its exact bound */
    if (fabs(lp->ub[leave_var] - lp->lb[leave_var]) <= 1e-12) {
        s->x[leave_var] = lp->lb[leave_var];
        s->status[leave_var] = VAR_FIXED;
    } else if (s->leave_to_ub) {
        s->x[leave_var] = lp->ub[leave_var];
        s->status[leave_var] = VAR_AT_UPPER;
    } else {
        s->x[leave_var] = lp->lb[leave_var];
        s->status[leave_var] = VAR_AT_LOWER;
    }

    /* Place entering variable into basis[p] */
    double new_xq = s->x[q] + theta * (double)dir;
    s->x[q] = new_xq;
    s->x_basic[p] = new_xq;
    s->basis[p] = q;
    s->status[q] = VAR_BASIC;

    /* Forrest-Tomlin eta update; refactorize if spike pivot small or eta limit hit */
    if (lu_update_ft(&s->lu, p, s->w_enter) != 0) {
        __attribute__((musttail)) return step_refactor(s);
    }

    /* Recompute dual multipliers pi = B^{-T} c_B for next pricing round */
    if (s->phase == 2) {
        recompute_dual_pi(s);
    }
    __attribute__((musttail)) return step_price(s);
}

/* ============================================================================
 * Solver Initialization & Entry Point
 * ============================================================================ */
void simplex_init(SimplexSolver *s, LpModel *lp, int max_iter) {
    memset(s, 0, sizeof(SimplexSolver));
    s->lp = lp;
    s->max_iter = max_iter;
    s->feas_tol = LP_FEAS_TOL;
    s->dual_tol = LP_DUAL_TOL;

    const int m = lp->m;
    const int n = lp->n_total;

    lu_init(&s->lu, m);
    s->basis = (int *)glorp_malloc((size_t)m * sizeof(int));
    s->status = (uint8_t *)glorp_malloc((size_t)n * sizeof(uint8_t));
    s->x = (double *)glorp_calloc((size_t)n, sizeof(double));
    s->x_basic = (double *)glorp_calloc((size_t)m, sizeof(double));
    s->pi = (double *)glorp_calloc((size_t)m, sizeof(double));
    s->c_work = (double *)glorp_calloc((size_t)n, sizeof(double));

    s->devex_w = (double *)glorp_malloc((size_t)n * sizeof(double));
    s->ref_set = (uint8_t *)glorp_malloc((size_t)n * sizeof(uint8_t));

    s->alpha = (double *)glorp_calloc((size_t)m, sizeof(double));
    s->w_enter = (double *)glorp_calloc((size_t)m, sizeof(double));
    s->rho = (double *)glorp_calloc((size_t)m, sizeof(double));
    s->rhs_tmp = (double *)glorp_calloc((size_t)m, sizeof(double));

    /* Initial non-basic structural variables at finite bound (or 0 if free) */
    for (int j = 0; j < lp->n_struct; j++) {
        if (fabs(lp->ub[j] - lp->lb[j]) <= 1e-12) {
            s->x[j] = lp->lb[j];
            s->status[j] = VAR_FIXED;
        } else if (lp->lb[j] > -LP_INF * 0.5) {
            s->x[j] = lp->lb[j];
            s->status[j] = VAR_AT_LOWER;
        } else if (lp->ub[j] < LP_INF * 0.5) {
            s->x[j] = lp->ub[j];
            s->status[j] = VAR_AT_UPPER;
        } else {
            s->x[j] = 0.0;
            s->status[j] = VAR_FREE;
        }
    }

    /* Initial basis = all logical variables n_struct .. n_struct + m - 1 */
    for (int i = 0; i < m; i++) {
        int col = lp->n_struct + i;
        s->basis[i] = col;
        s->status[col] = VAR_BASIC;
    }
}

LpStatus simplex_solve(SimplexSolver *s) {
    /* Initial Markowitz factorization (identity basis) + exact x_B */
    if (lu_factorize(&s->lu, s->lp, s->basis) != 0) {
        s->final_status = LP_STATUS_NUMERICAL;
        return s->final_status;
    }
    recompute_x_basic(s);

    /* Check if starting basis is already primal feasible */
    double infeas = build_phase1_objective(s);
    if (infeas <= s->feas_tol) {
        s->phase = 2;
        memcpy(s->c_work, s->lp->c, (size_t)s->lp->n_total * sizeof(double));
    } else {
        s->phase = 1;
    }

    devex_reset(s);
    recompute_dual_pi(s);

    s->final_status = step_price(s);

    /* Compute optimal objective via relaxed-SIMD dot product */
    s->optimal_obj = simd_dot_f64(s->lp->c, s->x, s->lp->n_total) + s->lp->obj_offset;
    return s->final_status;
}

/* Unscale solution back to original Netlib LP coordinates and verify primal/dual
 * feasibility and strong duality gap! */
void simplex_compute_residuals(SimplexSolver *s, const LpModel *orig_lp) {
    const LpModel *sc = s->lp;
    const int m = orig_lp->m;
    const int n = orig_lp->n_total;

    double *x_orig = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *pi_orig = (double *)glorp_malloc((size_t)m * sizeof(double));
    double *ax = (double *)glorp_calloc((size_t)m, sizeof(double));

    for (int j = 0; j < n; j++) {
        x_orig[j] = s->x[j] * sc->col_scale[j];
    }
    for (int i = 0; i < m; i++) {
        pi_orig[i] = s->pi[i] * sc->row_scale[i];
    }

    /* Primal residual: max(|A x - b|, bound violations) */
    for (int j = 0; j < n; j++) {
        double xj = x_orig[j];
        for (int p = orig_lp->col_ptr[j]; p < orig_lp->col_ptr[j + 1]; p++) {
            ax[orig_lp->row_idx[p]] += orig_lp->val[p] * xj;
        }
    }
    double p_res = 0.0;
    for (int i = 0; i < m; i++) {
        double e = fabs(ax[i] - orig_lp->b[i]);
        if (e > p_res) p_res = e;
    }
    for (int j = 0; j < n; j++) {
        if (orig_lp->lb[j] > -LP_INF * 0.5 && x_orig[j] < orig_lp->lb[j]) {
            double e = orig_lp->lb[j] - x_orig[j];
            if (e > p_res) p_res = e;
        }
        if (orig_lp->ub[j] < LP_INF * 0.5 && x_orig[j] > orig_lp->ub[j]) {
            double e = x_orig[j] - orig_lp->ub[j];
            if (e > p_res) p_res = e;
        }
    }

    /* Dual residual & strong duality check */
    double d_res = 0.0;
    double dual_obj = simd_dot_f64(pi_orig, orig_lp->b, m);
    for (int j = 0; j < n; j++) {
        double dot = 0.0;
        for (int p = orig_lp->col_ptr[j]; p < orig_lp->col_ptr[j + 1]; p++) {
            dot += orig_lp->val[p] * pi_orig[orig_lp->row_idx[p]];
        }
        double rc = orig_lp->c[j] - dot;
        uint8_t st = s->status[j];
        if (st == VAR_BASIC) {
            if (fabs(rc) > d_res) d_res = fabs(rc);
        } else if (st == VAR_AT_LOWER) {
            if (rc < 0.0 && -rc > d_res) d_res = -rc;
            if (orig_lp->lb[j] > -LP_INF * 0.5) dual_obj += rc * orig_lp->lb[j];
        } else if (st == VAR_AT_UPPER) {
            if (rc > 0.0 && rc > d_res) d_res = rc;
            if (orig_lp->ub[j] < LP_INF * 0.5) dual_obj += rc * orig_lp->ub[j];
        } else if (st == VAR_FIXED) {
            dual_obj += rc * orig_lp->lb[j];
        }
    }

    double primal_obj = simd_dot_f64(orig_lp->c, x_orig, n) + orig_lp->obj_offset;
    s->optimal_obj = primal_obj;
    s->primal_resid = p_res;
    s->dual_resid = d_res;
    s->duality_gap = fabs(primal_obj - (dual_obj + orig_lp->obj_offset));
}
