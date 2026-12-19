#ifndef QUANTUM_H
#define QUANTUM_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <wasm_simd128.h>

typedef struct {
    double re;
    double im;
} cpx_t;

typedef struct {
    uint32_t n_qubits;
    uint32_t dim; /* 2^n_qubits */
    cpx_t *data;  /* dim x dim row-major complex entries (16-byte aligned) */
} qmat_t;

typedef struct {
    uint32_t n_ops;
    uint32_t dim;
    qmat_t ops[4];
} kraus_channel_t;

/* density.c */
qmat_t qmat_alloc(uint32_t n_qubits);
void qmat_zero(qmat_t *m);
void qmat_identity(qmat_t *m);
void qmat_init_pure_state(qmat_t *rho, const cpx_t *psi);
void qmat_dagger(const qmat_t *src, qmat_t *dst);

/* C = A * B using Wasm SIMD128 f64x2 complex arithmetic */
void qmat_mul(const qmat_t *a, const qmat_t *b, qmat_t *c);
/* C += A * B */
void qmat_mul_add(const qmat_t *a, const qmat_t *b, qmat_t *c);

/* rho = U * rho * U^dagger */
void qmat_apply_unitary(qmat_t *rho, const qmat_t *u, qmat_t *tmp1, qmat_t *tmp2);

/* Diagnostics & invariants */
double qmat_trace_re(const qmat_t *rho);
double qmat_purity(const qmat_t *rho);
double qmat_hermiticity_err(const qmat_t *rho);
double qmat_min_diag(const qmat_t *rho);
double qmat_expect_z(const qmat_t *rho, uint32_t qubit);
double qmat_expect_zz(const qmat_t *rho, uint32_t q0, uint32_t q1);
double qmat_state_fidelity(const qmat_t *rho, const cpx_t *psi);

/* kraus.c */
void qbuild_single_qubit_op(qmat_t *out, uint32_t target_q, const cpx_t gate2x2[4]);
void qbuild_cnot(qmat_t *out, uint32_t control_q, uint32_t target_q);
void qbuild_rz_layer(qmat_t *out, const double *angles);

/* Build full 2^n x 2^n Kraus operator sums on target_q */
void kraus_build_amplitude_damping(kraus_channel_t *ch, uint32_t n_qubits, uint32_t target_q, double gamma);
void kraus_build_phase_damping(kraus_channel_t *ch, uint32_t n_qubits, uint32_t target_q, double lambda);
void kraus_build_depolarizing(kraus_channel_t *ch, uint32_t n_qubits, uint32_t target_q, double p);

/* Apply rho' = sum_k E_k * rho * E_k^dagger */
void kraus_apply_channel(qmat_t *rho, const kraus_channel_t *ch, qmat_t *accum, qmat_t *tmp1, qmat_t *tmp2);
/* Verify completeness: || sum_k E_k^dagger E_k - I ||_F */
double kraus_completeness_err(const kraus_channel_t *ch, qmat_t *accum, qmat_t *dag, qmat_t *prod);

#endif
