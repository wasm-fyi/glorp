#include "wbc.hpp"

void osqp_init_workspace(OsqpWorkspace *ws) {
    memset(ws, 0, sizeof(*ws));
    ws->sigma = 1e-6;
    ws->rho = 0.25;
    ws->alpha = 1.6;
}

static bool factor_kkt_ldlt(const WbcQpProblem *qp, OsqpWorkspace *ws) {
    // K = P + sigma * I + A^T * diag(rho_vec) * A
    for (int i = 0; i < WBC_N; i++) {
        for (int j = i; j < WBC_N; j++) {
            double s = qp->P[i * WBC_N + j];
            if (i == j) s += ws->sigma;
            for (int r = 0; r < WBC_M; r++) {
                s += ws->rho_vec[r] * qp->A[r * WBC_N + i] * qp->A[r * WBC_N + j];
            }
            ws->K[i * WBC_N + j] = s;
            ws->K[j * WBC_N + i] = s;
        }
    }

    // LDL^T factorization with modified-Cholesky diagonal regularization
    memset(ws->L, 0, sizeof(ws->L));
    for (int i = 0; i < WBC_N; i++) {
        ws->L[i * WBC_N + i] = 1.0;
        for (int j = 0; j < i; j++) {
            double sum = ws->K[i * WBC_N + j];
            for (int k = 0; k < j; k++) {
                sum -= ws->L[i * WBC_N + k] * ws->D[k] * ws->L[j * WBC_N + k];
            }
            ws->L[i * WBC_N + j] = sum / ws->D[j];
        }
        double d = ws->K[i * WBC_N + i];
        for (int k = 0; k < i; k++) {
            double lik = ws->L[i * WBC_N + k];
            d -= lik * lik * ws->D[k];
        }
        if (d < 1e-10) d = 1e-10;
        ws->D[i] = d;
    }
    return true;
}

// Tail-recursive forward substitution L * y = b
__attribute__((noinline))
static void ldlt_fwd_tail(const double *L, double *sol, int32_t row, int32_t n) {
    if (row >= n) return;
    double s = sol[row];
    const double *Lrow = &L[row * n];
    int32_t k = 0;
    v128_t vacc = wasm_f64x2_splat(0.0);
    for (; k + 2 <= row; k += 2) {
        v128_t vl = wasm_v128_load(&Lrow[k]);
        v128_t vx = wasm_v128_load(&sol[k]);
        vacc = wasm_f64x2_add(vacc, wasm_f64x2_mul(vl, vx));
    }
    s -= wasm_f64x2_extract_lane(vacc, 0) + wasm_f64x2_extract_lane(vacc, 1);
    for (; k < row; k++) {
        s -= Lrow[k] * sol[k];
    }
    sol[row] = s;
    __attribute__((musttail)) return ldlt_fwd_tail(L, sol, row + 1, n);
}

// Tail-recursive backward substitution L^T * x = D^-1 * y
__attribute__((noinline))
static void ldlt_bwd_tail(const double *L, double *sol, int32_t row, int32_t n) {
    if (row < 0) return;
    double s = sol[row];
    for (int32_t k = row + 1; k < n; k++) {
        s -= L[k * n + row] * sol[k];
    }
    sol[row] = s;
    __attribute__((musttail)) return ldlt_bwd_tail(L, sol, row - 1, n);
}

static void solve_kkt(const OsqpWorkspace *ws, const double *rhs, double *sol) {
    memcpy(sol, rhs, sizeof(double) * WBC_N);
    ldlt_fwd_tail(ws->L, sol, 0, WBC_N);
    for (int32_t i = 0; i < WBC_N; i++) {
        sol[i] /= ws->D[i];
    }
    ldlt_bwd_tail(ws->L, sol, WBC_N - 1, WBC_N);
}

// Relaxed-SIMD active-set fingerprint over constraint mask
static uint32_t fingerprint_active_set(const uint8_t *mask, int32_t m) {
    v128_t perm = wasm_i8x16_make(3, 14, 7, 0, 11, 2, 15, 6, 9, 12, 1, 8, 5, 10, 4, 13);
    v128_t wts = wasm_i8x16_make(13, 29, 47, 71, 19, 53, 89, 107, 17, 41, 79, 113, 23, 61, 97, 127);
    v128_t acc = wasm_i32x4_make(0x13579BDF, 0x2468ACE0, 0x55AA33CC, 0x77119933);

    int32_t i = 0;
    for (; i + 16 <= m; i += 16) {
        v128_t blk = wasm_v128_load(&mask[i]);
        v128_t sw = wasm_i8x16_relaxed_swizzle(blk, perm);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sw, wts, acc);
    }
    v128_t zero = wasm_i32x4_splat(0);
    v128_t neg1 = wasm_i32x4_splat(-1);
    v128_t nz = wasm_i32x4_ne(acc, zero);
    v128_t mixed = wasm_i32x4_relaxed_laneselect(acc, neg1, nz);

    uint32_t h = (uint32_t)wasm_i32x4_extract_lane(mixed, 0) ^
                 ((uint32_t)wasm_i32x4_extract_lane(mixed, 1) * 0x9E3779B1u) ^
                 ((uint32_t)wasm_i32x4_extract_lane(mixed, 2) * 0x85EBCA77u) ^
                 ((uint32_t)wasm_i32x4_extract_lane(mixed, 3) * 0xC2B2AE3Du);
    for (; i < m; i++) {
        h = (h ^ mask[i]) * 16777619u;
    }
    return h ^ (h >> 16);
}

__attribute__((noinline))
static int32_t admm_step_tail(const WbcQpProblem *qp, OsqpWorkspace *ws,
                              int32_t iter, int32_t max_iters) {
    if (iter >= max_iters) {
        ws->iters_taken = iter;
        return 0;
    }

    // 1. Build KKT RHS: sigma * x - q + A^T * (R * z - y)
    for (int i = 0; i < WBC_N; i++) {
        double s = ws->sigma * ws->x[i] - qp->q[i];
        for (int r = 0; r < WBC_M; r++) {
            s += qp->A[r * WBC_N + i] * (ws->rho_vec[r] * ws->z[r] - ws->y[r]);
        }
        ws->rhs[i] = s;
    }

    // 2. Solve linear system for x_tilde
    solve_kkt(ws, ws->rhs, ws->x_tilde);

    // 3. Compute z_tilde = A * x_tilde (also store Ax for residual check)
    double v_proj[WBC_M];
    for (int r = 0; r < WBC_M; r++) {
        const double *Arow = &qp->A[r * WBC_N];
        v128_t acc = wasm_f64x2_splat(0.0);
        for (int c = 0; c < WBC_N; c += 2) {
            v128_t va = wasm_v128_load(&Arow[c]);
            v128_t vx = wasm_v128_load(&ws->x_tilde[c]);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vx));
        }
        double ax = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        ws->Ax[r] = ax;
        ws->z_prev[r] = ws->z[r];
        v_proj[r] = ws->alpha * ax + (1.0 - ws->alpha) * ws->z[r] + ws->y[r] / ws->rho_vec[r];
    }

    // 4. Update x with over-relaxation
    for (int i = 0; i < WBC_N; i++) {
        ws->x[i] = ws->alpha * ws->x_tilde[i] + (1.0 - ws->alpha) * ws->x[i];
    }

    // 5. Box projection using Wasm 3.0 branch-hinted kernel
    ws->active_count = wbc_clamp_box_hinted(ws->z, v_proj, qp->l, qp->u, WBC_M, ws->active_mask);

    // 6. Dual variable update: y += rho * (alpha * Ax + (1 - alpha) * z_prev - z)
    for (int r = 0; r < WBC_M; r++) {
        double relax_ax = ws->alpha * ws->Ax[r] + (1.0 - ws->alpha) * ws->z_prev[r];
        ws->y[r] += ws->rho_vec[r] * (relax_ax - ws->z[r]);
    }

    // 7. Residual check every 10 iterations
    if ((iter % 10) == 9 || iter + 1 == max_iters) {
        double rp_inf = 0.0;
        double ax_norm = 0.0;
        double z_norm = 0.0;
        for (int r = 0; r < WBC_M; r++) {
            // Recompute A*x for exact primal residual
            const double *Arow = &qp->A[r * WBC_N];
            double ax = 0.0;
            for (int c = 0; c < WBC_N; c++) ax += Arow[c] * ws->x[c];
            double d = fabs(ax - ws->z[r]);
            if (d > rp_inf) rp_inf = d;
            double aa = fabs(ax);
            double zz = fabs(ws->z[r]);
            if (aa > ax_norm) ax_norm = aa;
            if (zz > z_norm) z_norm = zz;
        }

        double rd_inf = 0.0;
        double px_norm = 0.0;
        double aty_norm = 0.0;
        double q_norm = 0.0;
        for (int i = 0; i < WBC_N; i++) {
            double px = 0.0;
            for (int j = 0; j < WBC_N; j++) px += qp->P[i * WBC_N + j] * ws->x[j];
            double aty = 0.0;
            for (int r = 0; r < WBC_M; r++) aty += qp->A[r * WBC_N + i] * ws->y[r];
            double res = fabs(px + qp->q[i] + aty);
            if (res > rd_inf) rd_inf = res;
            if (fabs(px) > px_norm) px_norm = fabs(px);
            if (fabs(aty) > aty_norm) aty_norm = fabs(aty);
            if (fabs(qp->q[i]) > q_norm) q_norm = fabs(qp->q[i]);
        }

        ws->primal_res = rp_inf;
        ws->dual_res = rd_inf;

        double max_p = ax_norm > z_norm ? ax_norm : z_norm;
        double max_d = px_norm > aty_norm ? px_norm : aty_norm;
        if (q_norm > max_d) max_d = q_norm;
        double eps_p = 1e-4 + 1e-4 * max_p;
        double eps_d = 1e-4 + 1e-4 * max_d;

        if (wbc_check_converged_hinted(rp_inf, rd_inf, eps_p, eps_d)) {
            ws->iters_taken = iter + 1;
            ws->active_fingerprint = fingerprint_active_set(ws->active_mask, WBC_M);
            return 1;
        }

        // Adaptive rho update every 40 iterations if needed
        if ((iter % 40) == 39 && iter + 20 < max_iters) {
            double p_ratio = rp_inf / (max_p + 1e-9);
            double d_ratio = rd_inf / (max_d + 1e-9);
            if (p_ratio > 5.0 * d_ratio || d_ratio > 5.0 * p_ratio) {
                double scale = sqrt((p_ratio + 1e-9) / (d_ratio + 1e-9));
                if (scale > 4.0) scale = 4.0;
                if (scale < 0.25) scale = 0.25;
                ws->rho *= scale;
                if (ws->rho < 1e-3) ws->rho = 1e-3;
                if (ws->rho > 500.0) ws->rho = 500.0;
                for (int r = 0; r < WBC_M; r++) {
                    ws->rho_vec[r] = ws->is_eq[r] ? (100.0 * ws->rho) : ws->rho;
                }
                factor_kkt_ldlt(qp, ws);
                ws->refactor_count++;
            }
        }
    }

    __attribute__((musttail)) return admm_step_tail(qp, ws, iter + 1, max_iters);
}

int32_t osqp_solve(const WbcQpProblem *qp, OsqpWorkspace *ws, int32_t max_iters, bool warm_start) {
    if (!warm_start) {
        memset(ws->x, 0, sizeof(ws->x));
        memset(ws->z, 0, sizeof(ws->z));
        memset(ws->y, 0, sizeof(ws->y));
        ws->rho = 0.25;
    }
    ws->refactor_count = 0;

    for (int r = 0; r < WBC_M; r++) {
        ws->is_eq[r] = (fabs(qp->u[r] - qp->l[r]) < 1e-12) ? 1 : 0;
        ws->rho_vec[r] = ws->is_eq[r] ? (100.0 * ws->rho) : ws->rho;
    }
    factor_kkt_ldlt(qp, ws);
    ws->refactor_count++;

    int32_t conv = admm_step_tail(qp, ws, 0, max_iters);
    if (!conv) {
        ws->active_fingerprint = fingerprint_active_set(ws->active_mask, WBC_M);
    }
    return conv;
}

void wbc_extract_summary(const WbcQpProblem *qp, const OsqpWorkspace *ws, WbcStepSummary *out) {
    for (int c = 0; c < 3; c++) out->com_acc[c] = ws->x[c];
    out->total_fz = 0.0;
    for (int f = 0; f < WBC_NF; f++) {
        out->f_contact[f] = ws->x[WBC_NV + f];
        if (f % 3 == 2) out->total_fz += out->f_contact[f];
    }
    for (int j = 0; j < 12; j++) {
        int row = 34 + j;
        double tau = qp->h_bias[6 + j];
        for (int c = 0; c < WBC_N; c++) {
            tau += qp->A[row * WBC_N + c] * ws->x[c];
        }
        out->tau[j] = tau;
    }
    out->primal_res = ws->primal_res;
    out->dual_res = ws->dual_res;
    out->iters = ws->iters_taken;
    out->active_fp = ws->active_fingerprint;
}
