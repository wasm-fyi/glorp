#include "sqp.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static double l1_violation(int32_t m_eq, int32_t m_total, const double *c, double *max_v_out) {
    double sum = 0.0;
    double mx = 0.0;
    for (int32_t k = 0; k < m_eq; k++) {
        double v = fabs(c[k]);
        sum += v;
        if (v > mx) mx = v;
    }
    for (int32_t k = m_eq; k < m_total; k++) {
        double v = (c[k] < 0.0) ? (-c[k]) : 0.0;
        sum += v;
        if (v > mx) mx = v;
    }
    if (max_v_out) *max_v_out = mx;
    return sum;
}

static double merit_phi1(double f, int32_t m_eq, int32_t m_total, const double *c, double mu) {
    return f + mu * l1_violation(m_eq, m_total, c, NULL);
}

static double compute_kkt_residual(
    int32_t n,
    int32_t m_eq,
    int32_t m_total,
    const double *x,
    const double *lb,
    const double *ub,
    const double *grad_f,
    const double *c,
    const double *J,
    const double *lam
) {
    double max_grad = 0.0;
    for (int32_t j = 0; j < n; j++) {
        double gl = grad_f[j];
        for (int32_t k = 0; k < m_total; k++) {
            gl -= lam[k] * J[k * n + j];
        }
        /* Projected gradient residual wrt box bounds */
        if (x[j] <= lb[j] + 1e-8 && gl > 0.0) gl = 0.0;
        if (x[j] >= ub[j] - 1e-8 && gl < 0.0) gl = 0.0;
        double ag = fabs(gl);
        if (ag > max_grad) max_grad = ag;
    }
    double max_comp = 0.0;
    for (int32_t k = m_eq; k < m_total; k++) {
        double cp = fabs(lam[k] * c[k]);
        if (cp > max_comp) max_comp = cp;
    }
    return (max_grad > max_comp) ? max_grad : max_comp;
}

static void damped_bfgs_update(
    int32_t n,
    double *B,
    const double *s,
    const double *y
) {
    double Bs[SQP_MAX_N];
    for (int32_t i = 0; i < n; i++) {
        Bs[i] = sqp_dot(n, &B[i * n], s);
    }
    double sBs = sqp_dot(n, s, Bs);
    double sy = sqp_dot(n, s, y);
    if (sBs < 1e-14) return;

    /* Powell damping to ensure B stays strictly positive definite */
    double y_damp[SQP_MAX_N];
    double theta = 1.0;
    if (sy < 0.2 * sBs) {
        double denom = sBs - sy;
        if (denom > 1e-14) {
            theta = (0.8 * sBs) / denom;
        } else {
            theta = 0.0;
        }
    }
    for (int32_t i = 0; i < n; i++) {
        y_damp[i] = theta * y[i] + (1.0 - theta) * Bs[i];
    }
    double sy_new = sqp_dot(n, s, y_damp);
    if (sy_new < 1e-12) return;

    for (int32_t r = 0; r < n; r++) {
        for (int32_t c = 0; c < n; c++) {
            B[r * n + c] += (y_damp[r] * y_damp[c]) / sy_new - (Bs[r] * Bs[c]) / sBs;
        }
    }
}

typedef struct {
    const sqp_problem_t *prob;
    const sqp_options_t *opt;
    double x[SQP_MAX_N];
    double B[SQP_MAX_N * SQP_MAX_N];
    double lam[SQP_MAX_M];
    double f;
    double grad_f[SQP_MAX_N];
    double c[SQP_MAX_M];
    double J[SQP_MAX_M * SQP_MAX_N];
    double mu;
    /* Watchdog state */
    double x_watch[SQP_MAX_N];
    double B_watch[SQP_MAX_N * SQP_MAX_N];
    double phi_watch;
    int32_t watch_countdown;
    /* Counters */
    int32_t iter;
    int32_t qp_pivots;
    int32_t soc_steps;
    int32_t watchdog_restarts;
    int32_t converged;
} sqp_state_t;

static void sqp_eval_at(sqp_state_t *st, const double *x_in, double *f_out, double *gf_out, double *c_out, double *J_out) {
    st->prob->eval(st->prob->n, st->prob->m_total, x_in, f_out, gf_out, c_out, J_out, st->prob->ctx);
}

static void sqp_step_tail(sqp_state_t *st) {
    const sqp_problem_t *prob = st->prob;
    const sqp_options_t *opt = st->opt;
    int32_t n = prob->n;
    int32_t m_eq = prob->m_eq;
    int32_t m_tot = prob->m_total;

    double max_viol = 0.0;
    l1_violation(m_eq, m_tot, st->c, &max_viol);
    double kkt = compute_kkt_residual(n, m_eq, m_tot, st->x, prob->lb, prob->ub,
                                      st->grad_f, st->c, st->J, st->lam);

    if (st->iter > 0 && max_viol <= opt->tol_feas && kkt <= opt->tol_kkt) {
        st->converged = 1;
        return;
    }
    if (st->iter >= opt->max_iter) {
        return;
    }

    /* Trust-region / box step bounds */
    double dl[SQP_MAX_N], du[SQP_MAX_N];
    for (int32_t j = 0; j < n; j++) {
        dl[j] = prob->lb[j] - st->x[j];
        du[j] = prob->ub[j] - st->x[j];
        if (dl[j] < -2.0) dl[j] = -2.0;
        if (du[j] > 2.0) du[j] = 2.0;
    }

    double d[SQP_MAX_N];
    double lam_qp[SQP_MAX_M];
    int32_t qp_ok = qp_solve_active_set(n, m_eq, m_tot, st->B, st->grad_f, st->J, st->c,
                                        dl, du, d, lam_qp, &st->qp_pivots);
    if (!qp_ok) {
        qp_solve_elastic(n, m_eq, m_tot, st->B, st->grad_f, st->J, st->c,
                         dl, du, st->mu * 10.0 + 100.0, d, lam_qp, &st->qp_pivots);
    }

    /* Update L1 penalty mu to exceed ||lam_qp||_inf */
    double max_lam = 0.0;
    for (int32_t k = 0; k < m_tot; k++) {
        double al = fabs(lam_qp[k]);
        if (al > max_lam) max_lam = al;
    }
    if (st->mu < max_lam + 1.0) {
        st->mu = max_lam + 1.5;
    }

    double d_norm = 0.0;
    for (int32_t j = 0; j < n; j++) {
        double ad = fabs(d[j]);
        if (ad > d_norm) d_norm = ad;
    }
    if (d_norm < 1e-11 && max_viol <= opt->tol_feas) {
        memcpy(st->lam, lam_qp, (size_t)m_tot * sizeof(double));
        st->converged = 1;
        return;
    }

    double phi0 = merit_phi1(st->f, m_eq, m_tot, st->c, st->mu);
    double d_phi = sqp_dot(n, st->grad_f, d) - st->mu * l1_violation(m_eq, m_tot, st->c, NULL);

    /* Trial full step x_trial = x + d */
    double x_next[SQP_MAX_N], c_next[SQP_MAX_M], gf_next[SQP_MAX_N], J_next[SQP_MAX_M * SQP_MAX_N];
    double f_next = 0.0;
    for (int32_t j = 0; j < n; j++) {
        x_next[j] = st->x[j] + d[j];
        if (x_next[j] < prob->lb[j]) x_next[j] = prob->lb[j];
        if (x_next[j] > prob->ub[j]) x_next[j] = prob->ub[j];
    }
    sqp_eval_at(st, x_next, &f_next, NULL, c_next, NULL);
    double phi_full = merit_phi1(f_next, m_eq, m_tot, c_next, st->mu);

    double alpha = 1.0;
    int32_t accepted = 0;

    if (phi_full <= phi0 + 1e-4 * d_phi) {
        /* Standard Armijo acceptance at alpha=1 */
        accepted = 1;
        st->watch_countdown = opt->watchdog_len;
        memcpy(st->x_watch, x_next, (size_t)n * sizeof(double));
        memcpy(st->B_watch, st->B, (size_t)(n * n) * sizeof(double));
        st->phi_watch = phi_full;
    } else if (st->watch_countdown > 0 && d_norm < 0.75) {
        /* Watchdog relaxed step: accept full step temporarily to overcome Maratos effect */
        accepted = 1;
        st->watch_countdown--;
    } else {
        /* Try Second-Order Correction (SOC) before reverting or backtracking */
        double c_soc[SQP_MAX_M], d_soc[SQP_MAX_N], lam_soc[SQP_MAX_M];
        for (int32_t k = 0; k < m_tot; k++) {
            c_soc[k] = c_next[k] - sqp_dot(n, &st->J[k * n], d);
        }
        if (qp_solve_active_set(n, m_eq, m_tot, st->B, st->grad_f, st->J, c_soc,
                                dl, du, d_soc, lam_soc, &st->qp_pivots)) {
            double x_soc[SQP_MAX_N], c_try[SQP_MAX_M];
            double f_try = 0.0;
            for (int32_t j = 0; j < n; j++) {
                x_soc[j] = st->x[j] + d_soc[j];
                if (x_soc[j] < prob->lb[j]) x_soc[j] = prob->lb[j];
                if (x_soc[j] > prob->ub[j]) x_soc[j] = prob->ub[j];
            }
            sqp_eval_at(st, x_soc, &f_try, NULL, c_try, NULL);
            double phi_soc = merit_phi1(f_try, m_eq, m_tot, c_try, st->mu);
            if (phi_soc < phi0 + 1e-4 * d_phi) {
                memcpy(x_next, x_soc, (size_t)n * sizeof(double));
                memcpy(c_next, c_try, (size_t)m_tot * sizeof(double));
                memcpy(lam_qp, lam_soc, (size_t)m_tot * sizeof(double));
                f_next = f_try;
                accepted = 1;
                st->soc_steps++;
                st->watch_countdown = opt->watchdog_len;
                memcpy(st->x_watch, x_next, (size_t)n * sizeof(double));
                memcpy(st->B_watch, st->B, (size_t)(n * n) * sizeof(double));
                st->phi_watch = phi_soc;
            }
        }
    }

    if (!accepted) {
        /* If watchdog checkpoint is strictly better than current point, restart from checkpoint */
        if (phi0 > st->phi_watch + 1e-8) {
            memcpy(st->x, st->x_watch, (size_t)n * sizeof(double));
            memcpy(st->B, st->B_watch, (size_t)(n * n) * sizeof(double));
            sqp_eval_at(st, st->x, &st->f, st->grad_f, st->c, st->J);
            st->watch_countdown = 0;
            st->watchdog_restarts++;
            st->iter++;
            __attribute__((musttail)) return sqp_step_tail(st);
        }

        /* Backtracking Armijo line search on L1 merit */
        alpha = 0.5;
        for (int32_t ls = 0; ls < 16; ls++) {
            for (int32_t j = 0; j < n; j++) {
                x_next[j] = st->x[j] + alpha * d[j];
                if (x_next[j] < prob->lb[j]) x_next[j] = prob->lb[j];
                if (x_next[j] > prob->ub[j]) x_next[j] = prob->ub[j];
            }
            sqp_eval_at(st, x_next, &f_next, NULL, c_next, NULL);
            double phi_try = merit_phi1(f_next, m_eq, m_tot, c_next, st->mu);
            if (phi_try <= phi0 + 1e-4 * alpha * d_phi) {
                break;
            }
            alpha *= 0.5;
        }
        st->watch_countdown = opt->watchdog_len;
        memcpy(st->x_watch, x_next, (size_t)n * sizeof(double));
        memcpy(st->B_watch, st->B, (size_t)(n * n) * sizeof(double));
        st->phi_watch = merit_phi1(f_next, m_eq, m_tot, c_next, st->mu);
    }

    /* Evaluate gradients & Jacobian at x_next for BFGS update */
    sqp_eval_at(st, x_next, &f_next, gf_next, c_next, J_next);

    double s_vec[SQP_MAX_N], y_vec[SQP_MAX_N];
    for (int32_t j = 0; j < n; j++) {
        s_vec[j] = x_next[j] - st->x[j];
        double gl_new = gf_next[j];
        double gl_old = st->grad_f[j];
        for (int32_t k = 0; k < m_tot; k++) {
            gl_new -= lam_qp[k] * J_next[k * n + j];
            gl_old -= lam_qp[k] * st->J[k * n + j];
        }
        y_vec[j] = gl_new - gl_old;
    }

    damped_bfgs_update(n, st->B, s_vec, y_vec);

    memcpy(st->x, x_next, (size_t)n * sizeof(double));
    memcpy(st->lam, lam_qp, (size_t)m_tot * sizeof(double));
    st->f = f_next;
    memcpy(st->grad_f, gf_next, (size_t)n * sizeof(double));
    memcpy(st->c, c_next, (size_t)m_tot * sizeof(double));
    memcpy(st->J, J_next, (size_t)(m_tot * n) * sizeof(double));
    st->iter++;

    __attribute__((musttail)) return sqp_step_tail(st);
}

void sqp_solve(const sqp_problem_t *prob, const sqp_options_t *opt, sqp_result_t *res) {
    sqp_state_t *st = (sqp_state_t *)glorp_calloc(1, sizeof(sqp_state_t));
    st->prob = prob;
    st->opt = opt;
    st->mu = 10.0;
    st->watch_countdown = opt->watchdog_len;

    int32_t n = prob->n;
    for (int32_t j = 0; j < n; j++) {
        double v = prob->x0[j];
        if (v < prob->lb[j]) v = prob->lb[j];
        if (v > prob->ub[j]) v = prob->ub[j];
        st->x[j] = v;
        st->B[j * n + j] = 1.0;
    }

    sqp_eval_at(st, st->x, &st->f, st->grad_f, st->c, st->J);
    memcpy(st->x_watch, st->x, (size_t)n * sizeof(double));
    memcpy(st->B_watch, st->B, (size_t)(n * n) * sizeof(double));
    st->phi_watch = merit_phi1(st->f, prob->m_eq, prob->m_total, st->c, st->mu);

    sqp_step_tail(st);

    memcpy(res->x, st->x, (size_t)n * sizeof(double));
    memcpy(res->lambda, st->lam, (size_t)prob->m_total * sizeof(double));
    res->f_val = st->f;
    l1_violation(prob->m_eq, prob->m_total, st->c, &res->max_viol);
    res->kkt_res = compute_kkt_residual(n, prob->m_eq, prob->m_total, st->x, prob->lb, prob->ub,
                                        st->grad_f, st->c, st->J, st->lam);
    res->iterations = st->iter;
    res->qp_pivots = st->qp_pivots;
    res->soc_steps = st->soc_steps;
    res->watchdog_restarts = st->watchdog_restarts;
    res->converged = st->converged;
}
