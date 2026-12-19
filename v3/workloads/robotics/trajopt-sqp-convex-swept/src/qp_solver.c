#include "qp_solver.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

/* Dense Cholesky factorization M = L * L^T (N x N, N = TRAJ_VARS = 96) using Relaxed SIMD */
static bool cholesky_factor(double *L, const double *M, int32_t n) {
    memset(L, 0, (size_t)n * (size_t)n * sizeof(double));
    for (int32_t i = 0; i < n; i++) {
        double *Li = &L[(size_t)i * (size_t)n];
        for (int32_t j = 0; j <= i; j++) {
            const double *Lj = &L[(size_t)j * (size_t)n];
            v128_t acc = wasm_f64x2_splat(0.0);
            int32_t k = 0;
            for (; k + 1 < j; k += 2) {
                v128_t vi = wasm_v128_load(&Li[k]);
                v128_t vj = wasm_v128_load(&Lj[k]);
                acc = wasm_f64x2_relaxed_madd(vi, vj, acc);
            }
            double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            if (k < j) sum += Li[k] * Lj[k];

            double val = M[(size_t)i * (size_t)n + (size_t)j] - sum;
            if (i == j) {
                if (val <= 1e-12) return false;
                Li[j] = sqrt(val);
            } else {
                Li[j] = val / Lj[j];
            }
        }
    }
    return true;
}

static void cholesky_solve(const double *L, const double *rhs, double *x, int32_t n) {
    /* Forward substitution L * y = rhs */
    for (int32_t i = 0; i < n; i++) {
        const double *Li = &L[(size_t)i * (size_t)n];
        v128_t acc = wasm_f64x2_splat(0.0);
        int32_t k = 0;
        for (; k + 1 < i; k += 2) {
            acc = wasm_f64x2_relaxed_madd(wasm_v128_load(&Li[k]), wasm_v128_load(&x[k]), acc);
        }
        double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        if (k < i) sum += Li[k] * x[k];
        x[i] = (rhs[i] - sum) / Li[i];
    }
    /* Back substitution L^T * x = y */
    for (int32_t i = n - 1; i >= 0; i--) {
        double sum = 0.0;
        for (int32_t k = i + 1; k < n; k++) {
            sum += L[(size_t)k * (size_t)n + (size_t)i] * x[k];
        }
        x[i] = (x[i] - sum) / L[(size_t)i * (size_t)n + (size_t)i];
    }
}

static inline double eval_constraint_dot(const SweptConstraint *c, const double *dq) {
    const double *x0 = &dq[c->t_idx * TRAJ_DOF];
    const double *x1 = &dq[(c->t_idx + 1) * TRAJ_DOF];
    v128_t acc = wasm_f64x2_splat(0.0);
    for (int k = 0; k < TRAJ_DOF; k += 2) {
        acc = wasm_f64x2_relaxed_madd(wasm_v128_load(&c->a0[k]), wasm_v128_load(&x0[k]), acc);
        acc = wasm_f64x2_relaxed_madd(wasm_v128_load(&c->a1[k]), wasm_v128_load(&x1[k]), acc);
    }
    return wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
}

static double eval_model_objective(const TrajQPProblem *prob, const double *dq) {
    /* 0.5 * dq^T P dq + q^T dq + mu * sum max(0, d_safe - (g + a^T dq)) */
    double quad = 0.0;
    double lin = 0.0;
    for (int32_t i = 0; i < TRAJ_VARS; i++) {
        const double *Pi = &prob->P[(size_t)i * TRAJ_VARS];
        v128_t acc = wasm_f64x2_splat(0.0);
        for (int32_t j = 0; j < TRAJ_VARS; j += 2) {
            acc = wasm_f64x2_relaxed_madd(wasm_v128_load(&Pi[j]), wasm_v128_load(&dq[j]), acc);
        }
        double row_dot = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        quad += dq[i] * row_dot;
        lin  += prob->q_lin[i] * dq[i];
    }
    double pen = 0.0;
    for (int32_t c = 0; c < prob->num_cons; c++) {
        double s_lin = prob->cons[c].g_val + eval_constraint_dot(&prob->cons[c], dq);
        double viol = prob->cons[c].d_safe - s_lin;
        if (viol > 0.0) pen += prob->mu * viol;
    }
    return 0.5 * quad + lin + pen;
}

int32_t trajopt_solve_qp_admm(const TrajQPProblem *prob,
                              double dq_out[TRAJ_VARS],
                              double *model_obj_out) {
    const int32_t n = TRAJ_VARS;
    const int32_t m = prob->num_cons;

    const double rho_box = 4.0;
    const double rho_con = (prob->mu > 100.0) ? (prob->mu * 0.35) : 25.0;

    /* Form KKT matrix K = P + rho_box * I + rho_con * A^T A in Memory64 */
    double *K = (double *)glorp_malloc((size_t)n * (size_t)n * sizeof(double));
    double *L = (double *)glorp_malloc((size_t)n * (size_t)n * sizeof(double));
    memcpy(K, prob->P, (size_t)n * (size_t)n * sizeof(double));

    for (int32_t i = 0; i < n; i++) {
        K[(size_t)i * (size_t)n + (size_t)i] += rho_box + 1e-6;
    }

    /* Accumulate rho_con * A^T A exploiting block sparsity of [t, t+1] */
    for (int32_t c = 0; c < m; c++) {
        const SweptConstraint *sc = &prob->cons[c];
        int32_t b0 = sc->t_idx * TRAJ_DOF;
        int32_t b1 = (sc->t_idx + 1) * TRAJ_DOF;

        for (int i = 0; i < TRAJ_DOF; i++) {
            double ra0i = rho_con * sc->a0[i];
            double ra1i = rho_con * sc->a1[i];
            for (int j = 0; j < TRAJ_DOF; j++) {
                K[(size_t)(b0 + i) * (size_t)n + (size_t)(b0 + j)] += ra0i * sc->a0[j];
                K[(size_t)(b0 + i) * (size_t)n + (size_t)(b1 + j)] += ra0i * sc->a1[j];
                K[(size_t)(b1 + i) * (size_t)n + (size_t)(b0 + j)] += ra1i * sc->a0[j];
                K[(size_t)(b1 + i) * (size_t)n + (size_t)(b1 + j)] += ra1i * sc->a1[j];
            }
        }
    }

    if (!cholesky_factor(L, K, n)) {
        /* Fallback diagonal boost if ill-conditioned */
        for (int32_t i = 0; i < n; i++) K[(size_t)i * (size_t)n + (size_t)i] += 1.0;
        cholesky_factor(L, K, n);
    }

    double x[TRAJ_VARS];
    double z_box[TRAJ_VARS];
    double u_box[TRAJ_VARS];
    double rhs[TRAJ_VARS];
    memset(x, 0, sizeof(x));
    memset(z_box, 0, sizeof(z_box));
    memset(u_box, 0, sizeof(u_box));

    double *z_con = (double *)glorp_calloc((size_t)(m > 0 ? m : 1), sizeof(double));
    double *u_con = (double *)glorp_calloc((size_t)(m > 0 ? m : 1), sizeof(double));
    for (int32_t c = 0; c < m; c++) {
        z_con[c] = prob->cons[c].g_val;
    }

    const double mu_over_rho = prob->mu / rho_con;
    int32_t iters = 0;

    for (iters = 0; iters < 55; iters++) {
        /* 1. Build RHS = -q_lin + rho_box*(z_box - u_box) + rho_con * A^T (z_con - g - u_con) */
        for (int32_t i = 0; i < n; i++) {
            rhs[i] = -prob->q_lin[i] + rho_box * (z_box[i] - u_box[i]);
        }
        for (int32_t c = 0; c < m; c++) {
            const SweptConstraint *sc = &prob->cons[c];
            double w = rho_con * (z_con[c] - sc->g_val - u_con[c]);
            v128_t vw = wasm_f64x2_splat(w);
            int32_t b0 = sc->t_idx * TRAJ_DOF;
            int32_t b1 = (sc->t_idx + 1) * TRAJ_DOF;
            for (int k = 0; k < TRAJ_DOF; k += 2) {
                wasm_v128_store(&rhs[b0 + k],
                    wasm_f64x2_relaxed_madd(wasm_v128_load(&sc->a0[k]), vw, wasm_v128_load(&rhs[b0 + k])));
                wasm_v128_store(&rhs[b1 + k],
                    wasm_f64x2_relaxed_madd(wasm_v128_load(&sc->a1[k]), vw, wasm_v128_load(&rhs[b1 + k])));
            }
        }

        /* 2. Solve K * x = rhs via cached Cholesky factor */
        cholesky_solve(L, rhs, x, n);

        /* 3. Box projection z_box = clamp(x + u_box, l_box, u_box) & dual update */
        double max_res = 0.0;
        for (int32_t i = 0; i < n; i++) {
            double v = x[i] + u_box[i];
            double zn = v;
            if (zn < prob->l_box[i]) zn = prob->l_box[i];
            if (zn > prob->u_box[i]) zn = prob->u_box[i];
            double r_p = fabs(x[i] - zn);
            double r_d = fabs(zn - z_box[i]);
            if (r_p > max_res) max_res = r_p;
            if (r_d > max_res) max_res = r_d;
            z_box[i] = zn;
            u_box[i] += x[i] - zn;
        }

        /* 4. Exact proximal hinge-loss update for collision constraints */
        for (int32_t c = 0; c < m; c++) {
            const SweptConstraint *sc = &prob->cons[c];
            double ax = sc->g_val + eval_constraint_dot(sc, x);
            double v = ax + u_con[c];
            double zn;
            if (v >= sc->d_safe) {
                zn = v;
            } else if (v + mu_over_rho <= sc->d_safe) {
                zn = v + mu_over_rho;
            } else {
                zn = sc->d_safe;
            }
            double r_p = fabs(ax - zn);
            double r_d = fabs(zn - z_con[c]);
            if (r_p > max_res) max_res = r_p;
            if (r_d > max_res) max_res = r_d;
            z_con[c] = zn;
            u_con[c] += ax - zn;
        }

        if (max_res < 2e-4 && iters >= 10) {
            iters++;
            break;
        }
    }

    /* Return box-feasible primal iterate z_box */
    memcpy(dq_out, z_box, sizeof(double) * (size_t)n);
    if (model_obj_out) {
        *model_obj_out = eval_model_objective(prob, dq_out);
    }

    glorp_free(u_con);
    glorp_free(z_con);
    glorp_free(L);
    glorp_free(K);
    return iters;
}
