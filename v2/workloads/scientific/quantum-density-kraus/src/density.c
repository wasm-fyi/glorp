#include "quantum.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

qmat_t qmat_alloc(uint32_t n_qubits) {
    uint32_t dim = 1u << n_qubits;
    size_t bytes = (size_t)dim * (size_t)dim * sizeof(cpx_t);
    cpx_t *ptr = (cpx_t *)glorp_calloc(1, bytes);
    qmat_t m = { n_qubits, dim, ptr };
    return m;
}

void qmat_zero(qmat_t *m) {
    size_t bytes = (size_t)m->dim * (size_t)m->dim * sizeof(cpx_t);
    memset(m->data, 0, bytes);
}

void qmat_identity(qmat_t *m) {
    qmat_zero(m);
    for (uint32_t i = 0; i < m->dim; i++) {
        m->data[(size_t)i * m->dim + i].re = 1.0;
    }
}

void qmat_init_pure_state(qmat_t *rho, const cpx_t *psi) {
    uint32_t d = rho->dim;
    for (uint32_t i = 0; i < d; i++) {
        cpx_t a = psi[i];
        for (uint32_t j = 0; j < d; j++) {
            cpx_t b = psi[j];
            /* psi[i] * conj(psi[j]) */
            rho->data[(size_t)i * d + j].re = a.re * b.re + a.im * b.im;
            rho->data[(size_t)i * d + j].im = a.im * b.re - a.re * b.im;
        }
    }
}

void qmat_dagger(const qmat_t *src, qmat_t *dst) {
    uint32_t d = src->dim;
    for (uint32_t i = 0; i < d; i++) {
        for (uint32_t j = 0; j < d; j++) {
            cpx_t v = src->data[(size_t)j * d + i];
            dst->data[(size_t)i * d + j].re = v.re;
            dst->data[(size_t)i * d + j].im = -v.im;
        }
    }
}

static inline v128_t cpx_mul_simd(v128_t a, v128_t b) {
    /* a = [a_re, a_im], b = [b_re, b_im] */
    v128_t a_re = wasm_i64x2_shuffle(a, a, 0, 0);
    v128_t a_im = wasm_i64x2_shuffle(a, a, 1, 1);
    v128_t b_swap = wasm_i64x2_shuffle(b, b, 1, 0);
    v128_t prod1 = wasm_f64x2_mul(a_re, b);
    v128_t prod2 = wasm_f64x2_mul(a_im, b_swap);
    const v128_t sign_mask = wasm_f64x2_const(-1.0, 1.0);
    return wasm_f64x2_add(prod1, wasm_f64x2_mul(prod2, sign_mask));
}

static void qmat_mul_kernel(const qmat_t *a, const qmat_t *b, qmat_t *c, bool accumulate) {
    uint32_t d = a->dim;
    if (!accumulate) {
        qmat_zero(c);
    }
    for (uint32_t i = 0; i < d; i++) {
        const cpx_t *a_row = &a->data[(size_t)i * d];
        cpx_t *c_row = &c->data[(size_t)i * d];
        for (uint32_t k = 0; k < d; k++) {
            cpx_t aik = a_row[k];
            if (aik.re == 0.0 && aik.im == 0.0) continue;
            v128_t va_re = wasm_f64x2_splat(aik.re);
            v128_t va_im = wasm_f64x2_splat(aik.im);
            const v128_t sign_mask = wasm_f64x2_const(-1.0, 1.0);
            const cpx_t *b_row = &b->data[(size_t)k * d];
            for (uint32_t j = 0; j < d; j++) {
                v128_t vb = wasm_v128_load(&b_row[j]);
                v128_t vb_swap = wasm_i64x2_shuffle(vb, vb, 1, 0);
                v128_t term = wasm_f64x2_add(
                    wasm_f64x2_mul(va_re, vb),
                    wasm_f64x2_mul(wasm_f64x2_mul(va_im, vb_swap), sign_mask)
                );
                v128_t vc = wasm_v128_load(&c_row[j]);
                wasm_v128_store(&c_row[j], wasm_f64x2_add(vc, term));
            }
        }
    }
}

void qmat_mul(const qmat_t *a, const qmat_t *b, qmat_t *c) {
    qmat_mul_kernel(a, b, c, false);
}

void qmat_mul_add(const qmat_t *a, const qmat_t *b, qmat_t *c) {
    qmat_mul_kernel(a, b, c, true);
}

void qmat_apply_unitary(qmat_t *rho, const qmat_t *u, qmat_t *tmp1, qmat_t *tmp2) {
    qmat_dagger(u, tmp1);        /* tmp1 = U^dagger */
    qmat_mul(u, rho, tmp2);      /* tmp2 = U * rho */
    qmat_mul(tmp2, tmp1, rho);   /* rho  = U * rho * U^dagger */
}

double qmat_trace_re(const qmat_t *rho) {
    double tr = 0.0;
    for (uint32_t i = 0; i < rho->dim; i++) {
        tr += rho->data[(size_t)i * rho->dim + i].re;
    }
    return tr;
}

double qmat_purity(const qmat_t *rho) {
    /* Tr(rho^2) = sum_{i,j} |rho_{ij}|^2 since rho is Hermitian */
    uint32_t d = rho->dim;
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t n = (size_t)d * d;
    for (size_t idx = 0; idx < n; idx++) {
        v128_t v = wasm_v128_load(&rho->data[idx]);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(v, v));
    }
    return wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
}

double qmat_hermiticity_err(const qmat_t *rho) {
    uint32_t d = rho->dim;
    double err2 = 0.0;
    for (uint32_t i = 0; i < d; i++) {
        err2 += rho->data[(size_t)i * d + i].im * rho->data[(size_t)i * d + i].im;
        for (uint32_t j = i + 1; j < d; j++) {
            cpx_t a = rho->data[(size_t)i * d + j];
            cpx_t b = rho->data[(size_t)j * d + i];
            double dr = a.re - b.re;
            double di = a.im + b.im;
            err2 += 2.0 * (dr * dr + di * di);
        }
    }
    return sqrt(err2);
}

double qmat_min_diag(const qmat_t *rho) {
    double mn = rho->data[0].re;
    for (uint32_t i = 1; i < rho->dim; i++) {
        double v = rho->data[(size_t)i * rho->dim + i].re;
        if (v < mn) mn = v;
    }
    return mn;
}

double qmat_expect_z(const qmat_t *rho, uint32_t qubit) {
    double exp_val = 0.0;
    uint32_t mask = 1u << qubit;
    for (uint32_t i = 0; i < rho->dim; i++) {
        double sign = (i & mask) ? -1.0 : 1.0;
        exp_val += sign * rho->data[(size_t)i * rho->dim + i].re;
    }
    return exp_val;
}

double qmat_expect_zz(const qmat_t *rho, uint32_t q0, uint32_t q1) {
    double exp_val = 0.0;
    uint32_t m0 = 1u << q0;
    uint32_t m1 = 1u << q1;
    for (uint32_t i = 0; i < rho->dim; i++) {
        uint32_t parity = ((i & m0) ? 1u : 0u) ^ ((i & m1) ? 1u : 0u);
        double sign = parity ? -1.0 : 1.0;
        exp_val += sign * rho->data[(size_t)i * rho->dim + i].re;
    }
    return exp_val;
}

double qmat_state_fidelity(const qmat_t *rho, const cpx_t *psi) {
    /* <psi | rho | psi> */
    uint32_t d = rho->dim;
    v128_t acc = wasm_f64x2_splat(0.0);
    for (uint32_t i = 0; i < d; i++) {
        v128_t row_sum = wasm_f64x2_splat(0.0);
        for (uint32_t j = 0; j < d; j++) {
            v128_t r_ij = wasm_v128_load(&rho->data[(size_t)i * d + j]);
            v128_t p_j = wasm_v128_load(&psi[j]);
            row_sum = wasm_f64x2_add(row_sum, cpx_mul_simd(r_ij, p_j));
        }
        v128_t p_i_conj = wasm_f64x2_make(psi[i].re, -psi[i].im);
        acc = wasm_f64x2_add(acc, cpx_mul_simd(p_i_conj, row_sum));
    }
    return wasm_f64x2_extract_lane(acc, 0);
}
