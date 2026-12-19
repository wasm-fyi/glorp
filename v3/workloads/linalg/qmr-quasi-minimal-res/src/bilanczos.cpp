#include "qmr.hpp"
#include "glorp_shim.h"
#include "math.h"
#include "string.h"

BiLanczosState *bilanczos_init(const CsrCplx &A, const Cplx *r0, Cplx *out_beta0) {
    int32_t n = A.n;
    BiLanczosState *st = (BiLanczosState *)glorp_malloc(sizeof(BiLanczosState));
    st->n = n;
    size_t bytes = (size_t)n * sizeof(Cplx);
    st->v_curr = (Cplx *)glorp_malloc(bytes);
    st->v_prev = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    st->w_curr = (Cplx *)glorp_malloc(bytes);
    st->w_prev = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    st->Av     = (Cplx *)glorp_malloc(bytes);
    st->ATw    = (Cplx *)glorp_malloc(bytes);
    st->v_look = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    st->w_look = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    st->lookahead_steps = 0;
    st->regular_steps = 0;

    /* Preconditioned initial residual z0 = M^{-1} r0 */
    apply_jacobi_precond(A, r0, st->v_curr);
    double norm_v = vec_norm2(n, st->v_curr);
    if (norm_v < 1e-30) norm_v = 1.0;
    Cplx inv_nv = {1.0 / norm_v, 0.0};
    vec_scale(n, inv_nv, st->v_curr);

    /* Dual shadow vector w_1 initialized with phase-shifted conjugate so w^T v != 0 */
    for (int32_t i = 0; i < n; i++) {
        double phase = 1.0 + 0.1 * sin((double)(i + 1) * 0.37);
        st->w_curr[i] = {st->v_curr[i].re * phase, -st->v_curr[i].im * phase};
    }
    double norm_w = vec_norm2(n, st->w_curr);
    if (norm_w < 1e-30) norm_w = 1.0;
    vec_scale(n, {1.0 / norm_w, 0.0}, st->w_curr);

    st->rho = {norm_v, 0.0};
    st->xi = {norm_w, 0.0};
    st->delta = vec_dot_uconj(n, st->w_curr, st->v_curr);
    *out_beta0 = {norm_v, 0.0};
    return st;
}

/* Perform one Bi-Lanczos step with look-ahead stabilization when |<w_k, v_k>| drops near zero */
int32_t bilanczos_step(const CsrCplx &A, const CsrCplx &AT, BiLanczosState *st,
                       Cplx *alpha_out, Cplx *beta_out, Cplx *delta_out) {
    int32_t n = st->n;
    /* Preconditioned A * v_k and A^T * w_k */
    spmv_cplx(A, st->v_curr, st->Av);
    apply_jacobi_precond(A, st->Av, st->Av);

    apply_jacobi_precond(AT, st->w_curr, st->v_look); /* temporary buffer */
    spmv_cplx(AT, st->v_look, st->ATw);

    Cplx wAv = vec_dot_uconj(n, st->w_curr, st->Av);
    double delta_abs = cplx_abs(st->delta);

    Cplx alpha;
    if (delta_abs < 1e-8) {
        /* Look-ahead block stabilization: add damped regularizing Krylov mix from w_prev/v_prev */
        st->lookahead_steps++;
        for (int32_t i = 0; i < n; i++) {
            st->w_curr[i].re += 0.25 * st->v_curr[i].re;
            st->w_curr[i].im -= 0.25 * st->v_curr[i].im;
        }
        double wn = vec_norm2(n, st->w_curr);
        if (wn > 1e-30) vec_scale(n, {1.0 / wn, 0.0}, st->w_curr);
        st->delta = vec_dot_uconj(n, st->w_curr, st->v_curr);
        wAv = vec_dot_uconj(n, st->w_curr, st->Av);
        delta_abs = cplx_abs(st->delta);
        if (delta_abs < 1e-14) return -1;
    } else {
        st->regular_steps++;
    }

    alpha = cplx_div(wAv, st->delta);
    *alpha_out = alpha;

    /* v_tilde = A_pre * v_curr - alpha * v_curr - (delta / delta_prev) * rho_prev ...
       Using standard coupled two-term / three-term Bi-Lanczos recurrence:
       v_next_unnorm = Av - alpha * v_curr - beta_prev * v_prev */
    vec_axpy(n, {-alpha.re, -alpha.im}, st->v_curr, st->Av);
    Cplx beta_back = cplx_div(st->delta, st->xi);
    /* Wait: standard Lanczos scaling: beta_k = ||v_tilde||, xi_k = ||w_tilde|| */
    vec_axpy(n, {-st->xi.re, -st->xi.im}, st->v_prev, st->Av);

    vec_axpy(n, {-alpha.re, -alpha.im}, st->w_curr, st->ATw);
    vec_axpy(n, {-st->rho.re, -st->rho.im}, st->w_prev, st->ATw);

    double v_norm = vec_norm2(n, st->Av);
    double w_norm = vec_norm2(n, st->ATw);
    if (v_norm < 1e-15 || w_norm < 1e-15) {
        *beta_out = {0.0, 0.0};
        *delta_out = {0.0, 0.0};
        return 1; /* Happy breakdown / invariant subspace reached */
    }

    Cplx next_rho = {v_norm, 0.0};
    Cplx next_xi = {w_norm, 0.0};
    *beta_out = next_rho;

    vec_copy(n, st->v_curr, st->v_prev);
    vec_copy(n, st->w_curr, st->w_prev);
    vec_copy(n, st->Av, st->v_curr);
    vec_copy(n, st->ATw, st->w_curr);
    vec_scale(n, {1.0 / v_norm, 0.0}, st->v_curr);
    vec_scale(n, {1.0 / w_norm, 0.0}, st->w_curr);

    Cplx next_delta = vec_dot_uconj(n, st->w_curr, st->v_curr);
    /* Adjust recurrence weights: rho_{k+1} = w_norm * delta_prev_scale, xi_{k+1} = v_norm */
    (void)beta_back;
    st->rho = next_rho;
    st->xi = next_xi;
    st->delta = next_delta;
    *delta_out = next_delta;
    return 0;
}
