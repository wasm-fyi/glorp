#include "hyperdual.hpp"

static void chol_solve_6x6(const double L[36], const double rhs[6], double x[6]) {
    double y[6];
    for (int i = 0; i < 6; i++) {
        double s = rhs[i];
        for (int k = 0; k < i; k++) s -= L[i * 6 + k] * y[k];
        y[i] = s / L[i * 6 + i];
    }
    for (int i = 5; i >= 0; i--) {
        double s = y[i];
        for (int k = i + 1; k < 6; k++) s -= L[k * 6 + i] * x[k];
        x[i] = s / L[i * 6 + i];
    }
}

static uint32_t fingerprint_hessian(const double H[36]) {
    v128_t perm = wasm_i8x16_make(3, 14, 7, 0, 11, 2, 15, 6, 9, 12, 1, 8, 5, 10, 4, 13);
    v128_t wts = wasm_i8x16_make(13, 29, 47, 71, 19, 53, 89, 107, 17, 41, 79, 113, 23, 61, 97, 127);
    v128_t acc = wasm_i32x4_make(0x13579BDF, 0x2468ACE0, 0x55AA33CC, 0x77119933);
    v128_t zero = wasm_i32x4_splat(0);
    v128_t neg1 = wasm_i32x4_splat(-1);

    for (int i = 0; i < 36; i += 2) {
        v128_t v = wasm_v128_load(&H[i]);
        v128_t sw = wasm_i8x16_relaxed_swizzle(v, perm);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sw, wts, acc);
    }
    v128_t mask = wasm_i32x4_ne(acc, zero);
    v128_t sel = wasm_i32x4_relaxed_laneselect(acc, neg1, mask);
    return (uint32_t)wasm_i32x4_extract_lane(sel, 0) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 1) * 0x9E3779B1u) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 2) * 0x85EBCA77u) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 3) * 0xC2B2AE3Du);
}

__attribute__((noinline))
static void newton_ik_tail(const IkTarget *target, double q[6], double lambda,
                           int32_t iter, int32_t max_iters, IkResult *res) {
    double loss = 0.0, pos_err = 0.0;
    double grad[6], hess[36], L[36], dq[6];

    ik_eval_grad_hess(q, target, &loss, grad, hess, &pos_err);

    double gnorm = 0.0;
    for (int i = 0; i < 6; i++) gnorm += grad[i] * grad[i];
    gnorm = sqrt(gnorm);

    res->final_loss = loss;
    res->pos_err = pos_err;
    res->grad_norm = gnorm;
    res->iters = iter;
    res->hess_fp = fingerprint_hessian(hess);

    if (iter >= max_iters || gnorm < 1e-9) {
        memcpy(res->q_sol, q, sizeof(double) * 6);
        return;
    }

    // Attempt modified-Cholesky factorization using Wasm 3.0 try_table/throw exception guard
    double cur_lam = lambda;
    while (!ik_chol_6x6_guarded(hess, L, cur_lam)) {
        res->exn_fallbacks++;
        cur_lam = (cur_lam < 1e-4) ? 1e-3 : (cur_lam * 8.0);
        if (cur_lam > 1e6) break;
    }

    double neg_g[6];
    for (int i = 0; i < 6; i++) neg_g[i] = -grad[i];
    chol_solve_6x6(L, neg_g, dq);

    // Backtracking Armijo line search
    double alpha = 1.0;
    double dir_deriv = 0.0;
    for (int i = 0; i < 6; i++) dir_deriv += grad[i] * dq[i];

    bool accepted = false;
    double q_try[6];
    for (int ls = 0; ls < 10; ls++) {
        for (int i = 0; i < 6; i++) q_try[i] = q[i] + alpha * dq[i];
        HDual q_hd[6];
        for (int i = 0; i < 6; i++) q_hd[i] = HDual(q_try[i]);
        double loss_try = ik_eval_loss_hd(q_hd, target);
        if (loss_try <= loss + 1e-4 * alpha * dir_deriv) {
            accepted = true;
            break;
        }
        alpha *= 0.5;
    }

    if (accepted) {
        memcpy(q, q_try, sizeof(double) * 6);
        cur_lam *= 0.5;
        if (cur_lam < 1e-7) cur_lam = 1e-7;
    } else {
        cur_lam *= 4.0;
    }

    __attribute__((musttail)) return newton_ik_tail(target, q, cur_lam, iter + 1, max_iters, res);
}

void ik_solve_newton(const IkTarget *target, IkResult *res) {
    memset(res, 0, sizeof(*res));
    double q[6];
    memcpy(q, target->q_init, sizeof(q));
    newton_ik_tail(target, q, 1e-5, 0, 28, res);
}
