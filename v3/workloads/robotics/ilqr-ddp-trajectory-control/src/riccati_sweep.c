#include "ddp.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static void terminal_grad_hess(const DdpProblem *prob, const double *x, double *vx, double *vxx) {
    const int32_t nx = prob->nx;
    const double eps = 1e-5;
    const double inv2e = 1.0 / (2.0 * eps);
    const double inv_e2 = 1.0 / (eps * eps);
    double c0 = ddp_terminal_cost(prob, x);
    double xp[DDP_MAX_NX], xm[DDP_MAX_NX];

    memset(vxx, 0, (size_t)(nx * nx) * sizeof(double));
    for (int32_t j = 0; j < nx; j++) {
        memcpy(xp, x, (size_t)nx * sizeof(double));
        memcpy(xm, x, (size_t)nx * sizeof(double));
        xp[j] += eps;
        xm[j] -= eps;
        double cp = ddp_terminal_cost(prob, xp);
        double cm = ddp_terminal_cost(prob, xm);
        vx[j] = (cp - cm) * inv2e;
        vxx[j * nx + j] = (cp - 2.0 * c0 + cm) * inv_e2;
    }
}

static bool invert_spd_small(const double *A, int32_t n, double *A_inv) {
    if (n == 1) {
        if (A[0] <= 1e-9) return false;
        A_inv[0] = 1.0 / A[0];
        return true;
    }
    if (n == 2) {
        double a = A[0], b = A[1], d = A[3];
        double det = a * d - b * b;
        if (a <= 1e-9 || det <= 1e-12) return false;
        double inv_det = 1.0 / det;
        A_inv[0] =  d * inv_det;
        A_inv[1] = -b * inv_det;
        A_inv[2] = -b * inv_det;
        A_inv[3] =  a * inv_det;
        return true;
    }
    return false;
}

static double rollout_cost(const DdpProblem *prob, const double *x0, const double *U, double *X) {
    const int32_t nx = prob->nx;
    const int32_t nu = prob->nu;
    const int32_t T = prob->horizon;
    memcpy(X, x0, (size_t)nx * sizeof(double));
    double total = 0.0;
    for (int32_t t = 0; t < T; t++) {
        const double *xt = &X[t * nx];
        const double *ut = &U[t * nu];
        total += ddp_stage_cost(prob, xt, ut);
        ddp_step_dynamics(prob, xt, ut, &X[(t + 1) * nx]);
    }
    total += ddp_terminal_cost(prob, &X[T * nx]);
    return total;
}

/* Relaxed-SIMD matrix multiply C = A^T * B * D helper for small Riccati blocks */
static void mat_at_b_a(const double *A, int32_t rows, int32_t cols, const double *B, double *out) {
    /* out[cols x cols] = A^T [cols x rows] * B [rows x rows] * A [rows x cols] */
    double BA[DDP_MAX_NX * DDP_MAX_NX];
    for (int32_t i = 0; i < rows; i++) {
        for (int32_t j = 0; j < cols; j++) {
            v128_t acc = wasm_f64x2_splat(0.0);
            int32_t k = 0;
            for (; k + 1 < rows; k += 2) {
                v128_t vb = wasm_v128_load(&B[i * rows + k]);
                v128_t va = wasm_f64x2_make(A[k * cols + j], A[(k + 1) * cols + j]);
                acc = wasm_f64x2_relaxed_madd(vb, va, acc);
            }
            double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            if (k < rows) s += B[i * rows + k] * A[k * cols + j];
            BA[i * cols + j] = s;
        }
    }
    for (int32_t i = 0; i < cols; i++) {
        for (int32_t j = 0; j < cols; j++) {
            double s = 0.0;
            for (int32_t k = 0; k < rows; k++) {
                s += A[k * cols + i] * BA[k * cols + j];
            }
            out[i * cols + j] = s;
        }
    }
}

static bool backward_riccati_pass(const DdpProblem *prob, DdpWorkspace *ws, double mu,
                                  double *d1_out, double *d2_out) {
    const int32_t nx = prob->nx;
    const int32_t nu = prob->nu;
    const int32_t T = prob->horizon;

    double vx[DDP_MAX_NX];
    double vxx[DDP_MAX_NX * DDP_MAX_NX];
    terminal_grad_hess(prob, &ws->X[T * nx], vx, vxx);

    double d1 = 0.0, d2 = 0.0;

    for (int32_t t = T - 1; t >= 0; t--) {
        const double *xt = &ws->X[t * nx];
        const double *ut = &ws->U[t * nu];

        double fx[DDP_MAX_NX * DDP_MAX_NX], fu[DDP_MAX_NX * DDP_MAX_NU];
        double cx[DDP_MAX_NX], cu[DDP_MAX_NU];
        double cxx[DDP_MAX_NX * DDP_MAX_NX], cuu[DDP_MAX_NU * DDP_MAX_NU], cxu[DDP_MAX_NX * DDP_MAX_NU];
        double fxx_vx[DDP_MAX_NX * DDP_MAX_NX], fuu_vx[DDP_MAX_NU * DDP_MAX_NU], fxu_vx[DDP_MAX_NX * DDP_MAX_NU];

        ddp_linearize_stage(prob, xt, ut, fx, fu, cx, cu, cxx, cuu, cxu,
                            fxx_vx, fuu_vx, fxu_vx, vx);

        double qx[DDP_MAX_NX], qu[DDP_MAX_NU];
        double qxx[DDP_MAX_NX * DDP_MAX_NX], quu[DDP_MAX_NU * DDP_MAX_NU], qux[DDP_MAX_NU * DDP_MAX_NX];

        /* Q_x = c_x + f_x^T V_x */
        for (int32_t i = 0; i < nx; i++) {
            double s = cx[i];
            for (int32_t r = 0; r < nx; r++) s += fx[r * nx + i] * vx[r];
            qx[i] = s;
        }
        /* Q_u = c_u + f_u^T V_x */
        for (int32_t i = 0; i < nu; i++) {
            double s = cu[i];
            for (int32_t r = 0; r < nx; r++) s += fu[r * nu + i] * vx[r];
            qu[i] = s;
        }

        /* Q_xx = c_xx + f_x^T V_xx f_x + V_x * f_xx */
        mat_at_b_a(fx, nx, nx, vxx, qxx);
        for (int32_t i = 0; i < nx * nx; i++) qxx[i] += cxx[i] + fxx_vx[i];

        /* Q_uu = c_uu + f_u^T V_xx f_u + V_x * f_uu + mu * I */
        double vxx_fu[DDP_MAX_NX * DDP_MAX_NU];
        for (int32_t r = 0; r < nx; r++) {
            for (int32_t c = 0; c < nu; c++) {
                double s = 0.0;
                for (int32_t k = 0; k < nx; k++) s += vxx[r * nx + k] * fu[k * nu + c];
                vxx_fu[r * nu + c] = s;
            }
        }
        for (int32_t i = 0; i < nu; i++) {
            for (int32_t j = 0; j < nu; j++) {
                double s = cuu[i * nu + j] + fuu_vx[i * nu + j];
                for (int32_t r = 0; r < nx; r++) s += fu[r * nu + i] * vxx_fu[r * nu + j];
                if (i == j) s += mu;
                quu[i * nu + j] = s;
            }
        }

        /* Q_ux = c_xu^T + f_u^T V_xx f_x + (V_x * f_xu)^T */
        for (int32_t i = 0; i < nu; i++) {
            for (int32_t j = 0; j < nx; j++) {
                double s = cxu[j * nu + i] + fxu_vx[j * nu + i];
                for (int32_t r = 0; r < nx; r++) {
                    double vxx_fx_rj = 0.0;
                    for (int32_t k = 0; k < nx; k++) vxx_fx_rj += vxx[r * nx + k] * fx[k * nx + j];
                    s += fu[r * nu + i] * vxx_fx_rj;
                }
                qux[i * nx + j] = s;
            }
        }

        double quu_inv[DDP_MAX_NU * DDP_MAX_NU];
        if (!invert_spd_small(quu, nu, quu_inv)) {
            return false;
        }

        double *kt = &ws->k[t * nu];
        double *Kt = &ws->K[t * nu * nx];

        /* k_t = -Q_uu^-1 Q_u; K_t = -Q_uu^-1 Q_ux */
        for (int32_t i = 0; i < nu; i++) {
            double sk = 0.0;
            for (int32_t j = 0; j < nu; j++) sk -= quu_inv[i * nu + j] * qu[j];
            kt[i] = sk;

            for (int32_t c = 0; c < nx; c++) {
                double sK = 0.0;
                for (int32_t j = 0; j < nu; j++) sK -= quu_inv[i * nu + j] * qux[j * nx + c];
                Kt[i * nx + c] = sK;
            }
        }

        /* Expected cost change terms */
        for (int32_t i = 0; i < nu; i++) {
            d1 += kt[i] * qu[i];
            for (int32_t j = 0; j < nu; j++) {
                d2 += kt[i] * quu[i * nu + j] * kt[j];
            }
        }

        /* Update value function: V_x = Q_x + K^T Q_uu k + K^T Q_u + Q_ux^T k */
        double next_vx[DDP_MAX_NX];
        double next_vxx[DDP_MAX_NX * DDP_MAX_NX];
        for (int32_t i = 0; i < nx; i++) {
            double s = qx[i];
            for (int32_t r = 0; r < nu; r++) {
                s += Kt[r * nx + i] * qu[r] + qux[r * nx + i] * kt[r];
                for (int32_t c = 0; c < nu; c++) {
                    s += Kt[r * nx + i] * quu[r * nu + c] * kt[c];
                }
            }
            next_vx[i] = s;
        }
        /* V_xx = Q_xx + K^T Q_uu K + K^T Q_ux + Q_ux^T K (symmetrized) */
        for (int32_t i = 0; i < nx; i++) {
            for (int32_t j = i; j < nx; j++) {
                double s = qxx[i * nx + j];
                for (int32_t r = 0; r < nu; r++) {
                    s += Kt[r * nx + i] * qux[r * nx + j] + qux[r * nx + i] * Kt[r * nx + j];
                    for (int32_t c = 0; c < nu; c++) {
                        s += Kt[r * nx + i] * quu[r * nu + c] * Kt[c * nx + j];
                    }
                }
                next_vxx[i * nx + j] = s;
                next_vxx[j * nx + i] = s;
            }
        }
        memcpy(vx, next_vx, (size_t)nx * sizeof(double));
        memcpy(vxx, next_vxx, (size_t)(nx * nx) * sizeof(double));
    }

    *d1_out = d1;
    *d2_out = d2;
    return true;
}

bool ddp_solve(const DdpProblem *prob, DdpWorkspace *ws, int32_t max_iters) {
    const int32_t nx = prob->nx;
    const int32_t nu = prob->nu;
    const int32_t T = prob->horizon;

    double cost = rollout_cost(prob, prob->x0, ws->U, ws->X);
    ws->init_cost = cost;
    ws->accepted_steps = 0;
    ws->iters_used = 0;

    double mu = 1e-3;
    double dmu = 2.0;

    static const double alphas[7] = {1.0, 0.5, 0.25, 0.125, 0.0625, 0.03125, 0.015625};

    for (int32_t iter = 0; iter < max_iters; iter++) {
        ws->iters_used = iter + 1;
        double d1 = 0.0, d2 = 0.0;

        bool bp_ok = false;
        for (int32_t retry = 0; retry < 8; retry++) {
            if (backward_riccati_pass(prob, ws, mu, &d1, &d2)) {
                bp_ok = true;
                break;
            }
            dmu = (dmu > 2.0) ? (dmu * 2.0) : 2.0;
            mu *= dmu;
            if (mu > 1e6) break;
        }
        if (!bp_ok) break;

        if (fabs(d1) < 1e-6) break;

        bool accepted = false;
        for (int32_t a = 0; a < 7; a++) {
            double alpha = alphas[a];
            memcpy(ws->X_new, prob->x0, (size_t)nx * sizeof(double));
            double c_new = 0.0;

            for (int32_t t = 0; t < T; t++) {
                double *xt = &ws->X_new[t * nx];
                const double *x_ref = &ws->X[t * nx];
                const double *u_ref = &ws->U[t * nu];
                double *un = &ws->U_new[t * nu];
                const double *kt = &ws->k[t * nu];
                const double *Kt = &ws->K[t * nu * nx];

                for (int32_t i = 0; i < nu; i++) {
                    double du = alpha * kt[i];
                    for (int32_t j = 0; j < nx; j++) {
                        du += Kt[i * nx + j] * (xt[j] - x_ref[j]);
                    }
                    un[i] = u_ref[i] + du;
                }
                ddp_clamp_box_hint(un, prob->u_min, prob->u_max, nu);
                c_new += ddp_stage_cost(prob, xt, un);
                ddp_step_dynamics(prob, xt, un, &ws->X_new[(t + 1) * nx]);
            }
            c_new += ddp_terminal_cost(prob, &ws->X_new[T * nx]);

            if (ddp_armijo_accept_hint(c_new, cost, d1, d2, alpha)) {
                memcpy(ws->X, ws->X_new, (size_t)((T + 1) * nx) * sizeof(double));
                memcpy(ws->U, ws->U_new, (size_t)(T * nu) * sizeof(double));
                double rel = (cost - c_new) / (fabs(cost) + 1.0);
                cost = c_new;
                ws->accepted_steps++;
                accepted = true;
                dmu = (dmu < 0.5) ? (dmu * 0.5) : 0.5;
                mu = mu * dmu;
                if (mu < 1e-6) mu = 1e-6;
                if (rel < 1e-6 && alpha == 1.0) {
                    ws->final_cost = cost;
                    goto done;
                }
                break;
            }
        }

        if (!accepted) {
            dmu = (dmu > 2.0) ? (dmu * 2.0) : 2.0;
            mu *= dmu;
            if (mu > 1e6) break;
        }
    }

done:
    ws->final_cost = cost;
    double err = 0.0;
    for (int32_t i = 0; i < nx; i++) {
        double d = ws->X[T * nx + i] - prob->x_goal[i];
        err += d * d;
    }
    ws->goal_err = sqrt(err);
    return true;
}
