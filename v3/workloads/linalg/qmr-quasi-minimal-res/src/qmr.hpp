#pragma once

#include <stdint.h>
#include <stddef.h>

extern "C" {
void qmr_aux_reset(void);
void qmr_aux_save_vec(const void *src, uint32_t aux_off, uint32_t nbytes);
void qmr_aux_load_vec(uint32_t aux_off, void *dst, uint32_t nbytes);
double qmr_aux_norm2_f64(uint32_t aux_off, uint32_t count);
}

struct Cplx {
    double re;
    double im;

    inline Cplx operator+(const Cplx &o) const { return {re + o.re, im + o.im}; }
    inline Cplx operator-(const Cplx &o) const { return {re - o.re, im - o.im}; }
    inline Cplx operator*(const Cplx &o) const {
        return {re * o.re - im * o.im, re * o.im + im * o.re};
    }
    inline Cplx conj() const { return {re, -im}; }
    inline double norm2() const { return re * re + im * im; }
};

Cplx cplx_div(Cplx a, Cplx b);
double cplx_abs(Cplx a);

struct CsrCplx {
    int32_t n;
    int32_t nnz;
    int32_t *row_ptr;
    int32_t *col_idx;
    Cplx *vals;
    Cplx *diag_inv; /* Jacobi preconditioner M^{-1} */
};

CsrCplx build_convection_diffusion_csr(int32_t nx, int32_t ny, double peclet);
CsrCplx build_complex_helmholtz_csr(int32_t nx, int32_t ny, double wave_k, double damping);
CsrCplx build_lookahead_stress_csr(int32_t n);
CsrCplx build_transpose_csr(const CsrCplx &A);

void spmv_cplx(const CsrCplx &A, const Cplx *x, Cplx *y);
void spmv_precond(const CsrCplx &A, const Cplx *x, Cplx *y);
void apply_jacobi_precond(const CsrCplx &A, const Cplx *r, Cplx *z);

/* Vectorized operations */
Cplx vec_dot_uconj(int32_t n, const Cplx *x, const Cplx *y); /* sum x_i^T y_i (unconjugated bi-orthogonal) */
Cplx vec_dot_herm(int32_t n, const Cplx *x, const Cplx *y);  /* sum conj(x_i) * y_i */
double vec_norm2(int32_t n, const Cplx *x);
void vec_axpy(int32_t n, Cplx alpha, const Cplx *x, Cplx *y);
void vec_copy(int32_t n, const Cplx *src, Cplx *dst);
void vec_scale(int32_t n, Cplx alpha, Cplx *x);

/* Look-ahead Bi-Lanczos state */
struct BiLanczosState {
    int32_t n;
    Cplx *v_curr;
    Cplx *v_prev;
    Cplx *w_curr;
    Cplx *w_prev;
    Cplx *Av;
    Cplx *ATw;
    Cplx *v_look;
    Cplx *w_look;
    Cplx rho;
    Cplx xi;
    Cplx delta;
    int32_t lookahead_steps;
    int32_t regular_steps;
};

BiLanczosState *bilanczos_init(const CsrCplx &A, const Cplx *r0, Cplx *out_beta0);
int32_t bilanczos_step(const CsrCplx &A, const CsrCplx &AT, BiLanczosState *st,
                       Cplx *alpha_out, Cplx *beta_out, Cplx *delta_out);

struct QmrResult {
    int32_t iters;
    int32_t lookahead_count;
    double rel_residual;
    Cplx *x;
    uint64_t givens_digest;
};

QmrResult solve_qmr_lookahead(const CsrCplx &A, const CsrCplx &AT, const Cplx *b,
                              int32_t max_iters, double tol, uint32_t aux_base_off);
