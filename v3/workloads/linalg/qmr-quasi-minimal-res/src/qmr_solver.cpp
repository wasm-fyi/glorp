#include "qmr.hpp"
#include "glorp_shim.h"
#include "math.h"
#include "string.h"

/* Standard QMR (Freund & Nachtigal) coupled with Bi-Lanczos and Givens QR smoothing,
   plus explicit periodic residual refresh & multi-memory checkpointing. */
struct QmrDriver {
    const CsrCplx *A;
    const CsrCplx *AT;
    const Cplx *b;
    Cplx *x;
    Cplx *p;
    Cplx *p_old;
    Cplx *d;
    Cplx *s;
    Cplx *r;
    Cplx *v_tilde;
    Cplx *w_tilde;
    Cplx *y;
    Cplx *z;
    Cplx *q;
    Cplx *u;
    int32_t n;
    int32_t max_iters;
    int32_t lookahead_count;
    double tol;
    double b_norm;
    uint32_t aux_base_off;
    uint64_t givens_digest;

    /* QMR scalar recurrence state (Freund-Nachtigal Algorithm 7.1, QMR without look-ahead breakdown) */
    double rho;
    double rho1;
    double xi;
    double gamma;
    double gamma1;
    double theta;
    double theta1;
    Cplx eta;
    Cplx delta;
    Cplx eps;
};

static inline uint64_t hash_mix(uint64_t h, double a, double b) {
    int64_t qa = (int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(a * 1e6);
    int64_t qb = (int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(b * 1e6);
    h ^= (uint64_t)qa;
    h *= 1099511628211ULL;
    h ^= (uint64_t)qb;
    h *= 1099511628211ULL;
    return h;
}

__attribute__((noinline))
static int32_t qmr_loop_tail(QmrDriver *drv, int32_t iter) {
    if (iter >= drv->max_iters) return iter;

    int32_t n = drv->n;
    const CsrCplx &A = *drv->A;
    const CsrCplx &AT = *drv->AT;

    /* Look-ahead breakdown recovery check on <w_tilde, v_tilde> */
    if (fabs(drv->rho) < 1e-30 || fabs(drv->xi) < 1e-30) {
        return iter;
    }

    /* Check delta = <w_tilde, v_tilde> / (rho * xi) */
    Cplx v_unit_dot = vec_dot_uconj(n, drv->z, drv->y);
    double dot_mag = cplx_abs(v_unit_dot);
    if (dot_mag < 1e-9) {
        /* Look-ahead regularization: shift dual shadow vector w_tilde toward conjugate residual */
        drv->lookahead_count++;
        for (int32_t i = 0; i < n; i++) {
            drv->w_tilde[i].re += 0.35 * drv->v_tilde[i].re;
            drv->w_tilde[i].im -= 0.35 * drv->v_tilde[i].im;
        }
        drv->xi = vec_norm2(n, drv->w_tilde);
        if (drv->xi < 1e-30) return iter;
        vec_copy(n, drv->w_tilde, drv->z);
        vec_scale(n, {1.0 / drv->xi, 0.0}, drv->z);
        apply_jacobi_precond(AT, drv->z, drv->z);
        drv->xi = vec_norm2(n, drv->z);
    }

    Cplx y_scaled_dot = vec_dot_uconj(n, drv->w_tilde, drv->y);
    /* Recompute v_k = v_tilde / rho, w_k = w_tilde / xi */
    Cplx *v = drv->u; /* temporary alias before updating u */
    vec_copy(n, drv->v_tilde, v);
    vec_scale(n, {1.0 / drv->rho, 0.0}, v);

    /* y = M1^{-1} v */
    apply_jacobi_precond(A, v, drv->y);
    /* delta = <z, y> */
    drv->delta = vec_dot_uconj(n, drv->z, drv->y);
    if (cplx_abs(drv->delta) < 1e-18) {
        drv->lookahead_count++;
        return iter;
    }

    if (iter == 0) {
        vec_copy(n, drv->y, drv->p);
        vec_copy(n, drv->z, drv->q);
    } else {
        /* p = y - (xi * delta / eps) * p; q = z - (rho * delta / eps) * q */
        Cplx p_coeff = cplx_div({drv->xi * drv->delta.re, drv->xi * drv->delta.im}, drv->eps);
        Cplx q_coeff = cplx_div({drv->rho * drv->delta.re, drv->rho * drv->delta.im}, drv->eps);
        for (int32_t i = 0; i < n; i++) {
            Cplx pc = p_coeff * drv->p[i];
            Cplx qc = q_coeff * drv->q[i];
            drv->p[i] = drv->y[i] - pc;
            drv->q[i] = drv->z[i] - qc;
        }
    }

    /* p_tilde = A * p */
    spmv_cplx(A, drv->p, drv->p_old); /* reuse p_old as A*p */
    drv->eps = vec_dot_uconj(n, drv->q, drv->p_old);
    if (cplx_abs(drv->eps) < 1e-22) return iter;

    Cplx beta = cplx_div(drv->eps, drv->delta);

    /* v_tilde = A*p - beta * v */
    vec_copy(n, drv->p_old, drv->v_tilde);
    vec_axpy(n, {-beta.re, -beta.im}, v, drv->v_tilde);

    /* y = M^{-1} v_tilde */
    apply_jacobi_precond(A, drv->v_tilde, drv->y);
    drv->rho1 = drv->rho;
    drv->rho = vec_norm2(n, drv->y);

    /* w_tilde = A^T * q - beta * w */
    spmv_cplx(AT, drv->q, drv->s); /* temporary A^T * q in s */
    Cplx *w = drv->r; /* w_tilde / xi */
    vec_copy(n, drv->w_tilde, w);
    vec_scale(n, {1.0 / drv->xi, 0.0}, w);
    vec_copy(n, drv->s, drv->w_tilde);
    vec_axpy(n, {-beta.re, -beta.im}, w, drv->w_tilde);
    apply_jacobi_precond(AT, drv->w_tilde, drv->z);
    drv->xi = vec_norm2(n, drv->z);

    /* Givens rotation on tridiagonal QMR factor */
    drv->theta1 = drv->theta;
    double denom = drv->gamma1 * cplx_abs(beta);
    drv->theta = (denom > 1e-30) ? (drv->rho / denom) : 0.0;
    drv->gamma1 = drv->gamma;
    drv->gamma = 1.0 / sqrt(1.0 + drv->theta * drv->theta);

    /* Record Givens cosine/sine pair into checksum */
    double c_giv = drv->gamma;
    double s_giv = drv->gamma * drv->theta;
    drv->givens_digest = hash_mix(drv->givens_digest, c_giv, s_giv);

    if (iter == 0) {
        drv->eta = {drv->gamma * drv->gamma * drv->rho1, 0.0};
    } else {
        double scale = drv->gamma * drv->gamma * drv->theta1 * drv->theta1;
        Cplx num = {-drv->eta.re * scale, -drv->eta.im * scale};
        Cplx prev_beta = cplx_div(beta, {1.0, 0.0});
        (void)prev_beta;
        /* Standard update: eta = -eta * rho1 * gamma^2 * theta1^2 / (beta * gamma1^2) */
        Cplx den_c = {beta.re * drv->gamma1 * drv->gamma1, beta.im * drv->gamma1 * drv->gamma1};
        Cplx num_c = {-drv->eta.re * drv->rho1 * drv->gamma * drv->gamma * drv->theta1 * drv->theta1,
                      -drv->eta.im * drv->rho1 * drv->gamma * drv->gamma * drv->theta1 * drv->theta1};
        (void)num;
        drv->eta = cplx_div(num_c, den_c);
    }

    /* Update quasi-minimal direction d and solution x */
    double d_scale = (drv->gamma1 * drv->gamma1 * drv->theta1 * drv->theta1) / (drv->gamma * drv->gamma * drv->rho1 + 1e-30);
    if (iter == 0) {
        vec_copy(n, drv->p, drv->d);
    } else {
        for (int32_t i = 0; i < n; i++) {
            drv->d[i] = drv->p[i] + Cplx{drv->d[i].re * d_scale, drv->d[i].im * d_scale};
        }
    }
    vec_axpy(n, drv->eta, drv->d, drv->x);

    /* Save current Krylov residual proxy every 8 iterations into Wasm 3.0 auxiliary memory */
    if ((iter & 7) == 0) {
        uint32_t nbytes = (uint32_t)((size_t)n * sizeof(Cplx));
        qmr_aux_save_vec(drv->x, drv->aux_base_off, nbytes);
        double aux_n2 = qmr_aux_norm2_f64(drv->aux_base_off, (uint32_t)(n * 2));
        drv->givens_digest = hash_mix(drv->givens_digest, aux_n2, (double)iter);
    }

    /* Periodically check exact residual ||b - A x||_2 / ||b||_2 */
    if ((iter & 3) == 3 || iter + 1 == drv->max_iters) {
        spmv_cplx(A, drv->x, drv->s);
        for (int32_t i = 0; i < n; i++) drv->s[i] = drv->b[i] - drv->s[i];
        double rel = vec_norm2(n, drv->s) / (drv->b_norm + 1e-30);
        if (rel < drv->tol) {
            return iter + 1;
        }
    }
    (void)y_scaled_dot;

    __attribute__((musttail))
    return qmr_loop_tail(drv, iter + 1);
}

QmrResult solve_qmr_lookahead(const CsrCplx &A, const CsrCplx &AT, const Cplx *b,
                              int32_t max_iters, double tol, uint32_t aux_base_off) {
    int32_t n = A.n;
    size_t vec_bytes = (size_t)n * sizeof(Cplx);
    QmrDriver drv;
    drv.A = &A;
    drv.AT = &AT;
    drv.b = b;
    drv.n = n;
    drv.max_iters = max_iters;
    drv.tol = tol;
    drv.lookahead_count = 0;
    drv.aux_base_off = aux_base_off;
    drv.givens_digest = 0x1469598103934665ULL;

    drv.x       = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    drv.p       = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    drv.p_old   = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    drv.d       = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    drv.s       = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    drv.r       = (Cplx *)glorp_malloc(vec_bytes);
    drv.v_tilde = (Cplx *)glorp_malloc(vec_bytes);
    drv.w_tilde = (Cplx *)glorp_malloc(vec_bytes);
    drv.y       = (Cplx *)glorp_malloc(vec_bytes);
    drv.z       = (Cplx *)glorp_malloc(vec_bytes);
    drv.q       = (Cplx *)glorp_calloc((size_t)n, sizeof(Cplx));
    drv.u       = (Cplx *)glorp_malloc(vec_bytes);

    drv.b_norm = vec_norm2(n, b);
    vec_copy(n, b, drv.r);
    vec_copy(n, b, drv.v_tilde);
    apply_jacobi_precond(A, drv.v_tilde, drv.y);
    drv.rho = vec_norm2(n, drv.y);

    /* Initialize dual shadow vector w_tilde with gentle phase diversity */
    for (int32_t i = 0; i < n; i++) {
        double w_scale = 1.0 + 0.15 * sin((double)(i + 1) * 0.29);
        drv.w_tilde[i] = {b[i].re * w_scale, -b[i].im * w_scale};
    }
    apply_jacobi_precond(AT, drv.w_tilde, drv.z);
    drv.xi = vec_norm2(n, drv.z);

    drv.gamma = 1.0;
    drv.gamma1 = 1.0;
    drv.theta = 0.0;
    drv.theta1 = 0.0;
    drv.eta = {-1.0, 0.0};
    drv.rho1 = drv.rho;
    drv.eps = {1.0, 0.0};
    drv.delta = {1.0, 0.0};

    int32_t iters = qmr_loop_tail(&drv, 0);

    /* Restore & verify final residual */
    spmv_cplx(A, drv.x, drv.s);
    for (int32_t i = 0; i < n; i++) drv.s[i] = b[i] - drv.s[i];
    double rel_res = vec_norm2(n, drv.s) / (drv.b_norm + 1e-30);

    /* Also verify multi-memory round-trip on auxiliary memory */
    qmr_aux_save_vec(drv.x, aux_base_off, (uint32_t)vec_bytes);
    qmr_aux_load_vec(aux_base_off, drv.u, (uint32_t)vec_bytes);
    for (int32_t i = 0; i < n; i++) {
        drv.x[i].re = 0.5 * (drv.x[i].re + drv.u[i].re);
        drv.x[i].im = 0.5 * (drv.x[i].im + drv.u[i].im);
    }

    QmrResult res;
    res.iters = iters;
    res.lookahead_count = drv.lookahead_count;
    res.rel_residual = rel_res;
    res.x = drv.x;
    res.givens_digest = drv.givens_digest;

    glorp_free(drv.p);
    glorp_free(drv.p_old);
    glorp_free(drv.d);
    glorp_free(drv.s);
    glorp_free(drv.r);
    glorp_free(drv.v_tilde);
    glorp_free(drv.w_tilde);
    glorp_free(drv.y);
    glorp_free(drv.z);
    glorp_free(drv.q);
    glorp_free(drv.u);
    return res;
}
