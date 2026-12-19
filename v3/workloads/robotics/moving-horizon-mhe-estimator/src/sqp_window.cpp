#include "mhe.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static double dot_relaxed_mhe(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) s += a[i] * b[i];
    return s;
}

static bool cholesky_solve(const double *A_in, const double *b_in, int32_t n, double *x) {
    double *L = static_cast<double *>(glorp_calloc(static_cast<size_t>(n * n), sizeof(double)));
    double *y = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    if (!L || !y) {
        glorp_free(y);
        glorp_free(L);
        return false;
    }

    for (int32_t i = 0; i < n; i++) {
        for (int32_t j = 0; j <= i; j++) {
            double s = A_in[i * n + j];
            if (j > 0) {
                s -= dot_relaxed_mhe(&L[i * n], &L[j * n], j);
            }
            if (i == j) {
                if (s <= 1e-12) {
                    glorp_free(y);
                    glorp_free(L);
                    return false;
                }
                L[i * n + j] = sqrt(s);
            } else {
                L[i * n + j] = s / L[j * n + j];
            }
        }
    }

    for (int32_t i = 0; i < n; i++) {
        double s = b_in[i];
        if (i > 0) s -= dot_relaxed_mhe(&L[i * n], y, i);
        y[i] = s / L[i * n + i];
    }

    for (int32_t i = n - 1; i >= 0; i--) {
        double s = y[i];
        for (int32_t k = i + 1; k < n; k++) {
            s -= L[k * n + i] * x[k];
        }
        x[i] = s / L[i * n + i];
    }

    glorp_free(y);
    glorp_free(L);
    return true;
}

/* Single-rigid-body planar legged dynamics step with contact force & disturbance dz */
static void srb_dynamics(const double *xk, const double *uk, double dt, int32_t stance, double *x_next) {
    const double mass = 12.0, g = 9.81, Iyy = 0.45, leg_arm = 0.25;
    double px = xk[0], pz = xk[1], th = xk[2];
    double vx = xk[3], vz = xk[4], dz = xk[5];
    double fx = stance ? uk[0] : 0.0;
    double fz = stance ? uk[1] : 0.0;

    double ax = (fx - 0.15 * vx) / mass;
    double az = (fz + dz) / mass - g - 0.05 * vz;
    double alpha = (leg_arm * (fx * cos(th) - fz * sin(th)) - 0.12 * th) / Iyy;

    x_next[0] = px + vx * dt + 0.5 * ax * dt * dt;
    x_next[1] = pz + vz * dt + 0.5 * az * dt * dt;
    x_next[2] = th + 0.5 * dt * alpha;
    x_next[3] = vx + ax * dt;
    x_next[4] = vz + az * dt;
    x_next[5] = dz; /* random-walk disturbance persistence */
}

static void eval_window_residuals(const MheArrivalCost *arrival, const MheObs *obs_win,
                                  const double *w, double dt, double mu_fric,
                                  const int32_t *active_mask, double *res, int32_t *out_m) {
    int32_t m = 0;

    /* 1. Arrival cost prior on node 0: L_pi * (x_0 - x_bar), approximated via sqrt diag/Pi */
    for (int32_t i = 0; i < MHE_NX; i++) {
        double acc = 0.0;
        for (int32_t j = 0; j < MHE_NX; j++) {
            acc += arrival->Pi[i * MHE_NX + j] * (w[j] - arrival->x_bar[j]);
        }
        /* Scale by 0.25 so residual^2 matches quadratic weight */
        res[m++] = 0.25 * acc;
    }

    /* 2. Per-step measurement + dynamics + active inequality residuals */
    for (int32_t k = 0; k < MHE_WINDOW; k++) {
        const double *xk = &w[k * MHE_NSTEP];
        const double *uk = &w[k * MHE_NSTEP + MHE_NX];
        const MheObs *ob = &obs_win[k];

        /* Position + velocity measurements */
        res[m++] = 6.0 * (xk[0] - ob->z_px);
        res[m++] = 6.0 * (xk[1] - ob->z_pz);
        res[m++] = 4.5 * (xk[3] - ob->z_vx);
        res[m++] = 4.5 * (xk[4] - ob->z_vz);

        /* IMU specific force measurement residual */
        double fz = ob->in_stance ? uk[1] : 0.0;
        double fx = ob->in_stance ? uk[0] : 0.0;
        double pred_ax = (fx - 0.15 * xk[3]) / 12.0;
        double pred_az = (fz + xk[5]) / 12.0 - 9.81 - 0.05 * xk[4];
        res[m++] = 2.0 * (pred_ax - ob->z_acc_x);
        res[m++] = 2.0 * (pred_az - ob->z_acc_z);
        res[m++] = 3.0 * (xk[2] - ob->z_gyro);

        /* Regularization on contact force around nominal body weight */
        if (ob->in_stance) {
            res[m++] = 0.08 * fx;
            res[m++] = 0.08 * (fz - 12.0 * 9.81);
        } else {
            res[m++] = 5.0 * uk[0];
            res[m++] = 5.0 * uk[1];
        }

        /* Dynamics defect to k+1 */
        if (k + 1 < MHE_WINDOW) {
            double x_pred[MHE_NX];
            srb_dynamics(xk, uk, dt, ob->in_stance, x_pred);
            const double *x_next = &w[(k + 1) * MHE_NSTEP];
            for (int32_t i = 0; i < MHE_NX; i++) {
                double wt = (i == 5) ? 4.0 : 12.0;
                res[m++] = wt * (x_next[i] - x_pred[i]);
            }
        }

        /* Active-set inequality barrier residuals */
        int32_t am = active_mask[k];
        if (am & 1) res[m++] = 15.0 * (xk[5] - (-60.0));
        if (am & 2) res[m++] = 15.0 * (xk[5] - 60.0);
        if (am & 4) res[m++] = 20.0 * uk[1];
        if (am & 8) {
            double sign_fx = (uk[0] >= 0.0) ? 1.0 : -1.0;
            res[m++] = 18.0 * (sign_fx * uk[0] - mu_fric * uk[1]);
        }
    }

    *out_m = m;
}

typedef struct {
    const MheArrivalCost *arrival;
    const MheObs *obs_win;
    double dt;
    double mu_fric;
    double *w;
    int32_t *stance_flags;
    int32_t *active_mask;
    double *H;
    double *g;
    double *J;
    double *r0;
    double *r1;
    double *dw;
    double *w_try;
    int32_t max_iters;
    int32_t ineq_hits;
    int32_t iters_done;
} SqpCtx;

__attribute__((noinline)) static void sqp_step_odd(SqpCtx *ctx, int32_t iter);

static inline bool sqp_iteration_body(SqpCtx *ctx) {
    int32_t hits = mhe_check_bounds_hint(ctx->w, MHE_WINDOW, ctx->stance_flags,
                                         ctx->mu_fric, -60.0, 60.0, ctx->active_mask);
    ctx->ineq_hits += hits;

    int32_t m = 0;
    eval_window_residuals(ctx->arrival, ctx->obs_win, ctx->w, ctx->dt, ctx->mu_fric,
                          ctx->active_mask, ctx->r0, &m);
    double cost0 = 0.5 * dot_relaxed_mhe(ctx->r0, ctx->r0, m);

    /* Assemble Jacobian J (m x NV) by central/forward finite difference */
    const double eps = 1e-5;
    const double inv_eps = 1.0 / eps;
    for (int32_t j = 0; j < MHE_NV; j++) {
        double saved = ctx->w[j];
        ctx->w[j] = saved + eps;
        int32_t m_dummy = 0;
        eval_window_residuals(ctx->arrival, ctx->obs_win, ctx->w, ctx->dt, ctx->mu_fric,
                              ctx->active_mask, ctx->r1, &m_dummy);
        ctx->w[j] = saved;
        for (int32_t i = 0; i < m; i++) {
            ctx->J[j * m + i] = (ctx->r1[i] - ctx->r0[i]) * inv_eps;
        }
    }

    /* Normal equations: H = J^T J + reg * I, g = J^T r0 (stored column-major in J[j*m + i]) */
    for (int32_t j = 0; j < MHE_NV; j++) {
        ctx->g[j] = dot_relaxed_mhe(&ctx->J[j * m], ctx->r0, m);
        for (int32_t k = j; k < MHE_NV; k++) {
            double hjk = dot_relaxed_mhe(&ctx->J[j * m], &ctx->J[k * m], m);
            if (j == k) hjk += 1e-4;
            ctx->H[j * MHE_NV + k] = hjk;
            ctx->H[k * MHE_NV + j] = hjk;
        }
    }

    double neg_g[MHE_NV];
    for (int32_t j = 0; j < MHE_NV; j++) neg_g[j] = -ctx->g[j];
    if (!cholesky_solve(ctx->H, neg_g, MHE_NV, ctx->dw)) {
        return true;
    }

    double gd = dot_relaxed_mhe(ctx->g, ctx->dw, MHE_NV);
    if (dot_relaxed_mhe(ctx->dw, ctx->dw, MHE_NV) < 1e-10) {
        return true;
    }

    double alpha = 1.0;
    bool accepted = false;
    for (int32_t ls = 0; ls < 5; ls++) {
        for (int32_t j = 0; j < MHE_NV; j++) {
            ctx->w_try[j] = ctx->w[j] + alpha * ctx->dw[j];
        }
        int32_t m_try = 0;
        eval_window_residuals(ctx->arrival, ctx->obs_win, ctx->w_try, ctx->dt, ctx->mu_fric,
                              ctx->active_mask, ctx->r1, &m_try);
        double c_try = 0.5 * dot_relaxed_mhe(ctx->r1, ctx->r1, m_try);
        if (mhe_armijo_ratio_hint(c_try, cost0, gd, alpha) >= 1e-4) {
            memcpy(ctx->w, ctx->w_try, static_cast<size_t>(MHE_NV) * sizeof(double));
            accepted = true;
            break;
        }
        alpha *= 0.5;
    }

    return !accepted;
}

__attribute__((noinline)) static void sqp_step_even(SqpCtx *ctx, int32_t iter) {
    if (iter >= ctx->max_iters) return;
    ctx->iters_done = iter + 1;
    if (sqp_iteration_body(ctx)) return;
    __attribute__((musttail))
    return sqp_step_odd(ctx, iter + 1);
}

__attribute__((noinline)) static void sqp_step_odd(SqpCtx *ctx, int32_t iter) {
    if (iter >= ctx->max_iters) return;
    ctx->iters_done = iter + 1;
    if (sqp_iteration_body(ctx)) return;
    __attribute__((musttail))
    return sqp_step_even(ctx, iter + 1);
}

void mhe_solve_window_sqp(const MheArrivalCost *arrival, const MheObs *obs_win,
                          double dt, double mu_fric, double *w_win,
                          int32_t *out_iters, int32_t *out_ineq_hits) {
    constexpr int32_t MAX_RES = 320;
    int32_t stance_flags[MHE_WINDOW];
    int32_t active_mask[MHE_WINDOW];
    for (int32_t k = 0; k < MHE_WINDOW; k++) {
        stance_flags[k] = obs_win[k].in_stance;
        active_mask[k] = 0;
    }

    double *H = static_cast<double *>(glorp_malloc(static_cast<size_t>(MHE_NV * MHE_NV) * sizeof(double)));
    double *g = static_cast<double *>(glorp_malloc(static_cast<size_t>(MHE_NV) * sizeof(double)));
    double *J = static_cast<double *>(glorp_malloc(static_cast<size_t>(MHE_NV * MAX_RES) * sizeof(double)));
    double *r0 = static_cast<double *>(glorp_malloc(static_cast<size_t>(MAX_RES) * sizeof(double)));
    double *r1 = static_cast<double *>(glorp_malloc(static_cast<size_t>(MAX_RES) * sizeof(double)));
    double *dw = static_cast<double *>(glorp_malloc(static_cast<size_t>(MHE_NV) * sizeof(double)));
    double *w_try = static_cast<double *>(glorp_malloc(static_cast<size_t>(MHE_NV) * sizeof(double)));

    SqpCtx ctx;
    ctx.arrival = arrival;
    ctx.obs_win = obs_win;
    ctx.dt = dt;
    ctx.mu_fric = mu_fric;
    ctx.w = w_win;
    ctx.stance_flags = stance_flags;
    ctx.active_mask = active_mask;
    ctx.H = H;
    ctx.g = g;
    ctx.J = J;
    ctx.r0 = r0;
    ctx.r1 = r1;
    ctx.dw = dw;
    ctx.w_try = w_try;
    ctx.max_iters = 5;
    ctx.ineq_hits = 0;
    ctx.iters_done = 0;

    sqp_step_even(&ctx, 0);

    /* Final Hessian build at converged iterate for marginalizer caller if needed */
    *out_iters = ctx.iters_done;
    *out_ineq_hits = ctx.ineq_hits;

    glorp_free(w_try);
    glorp_free(dw);
    glorp_free(r1);
    glorp_free(r0);
    glorp_free(J);
    glorp_free(g);
    glorp_free(H);
}
