#include "csr.h"
#include "spgemm.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static inline int64_t round_i64(double x) {
    return x >= 0.0 ? (int64_t)(x + 0.5) : (int64_t)(x - 0.5);
}

static uint64_t hash_csr(uint64_t seed, const CsrMat *m) {
    XXH64_state_t state;
    XXH64_reset(&state, seed);
    XXH64_update(&state, &m->nrows, sizeof(m->nrows));
    XXH64_update(&state, &m->ncols, sizeof(m->ncols));
    XXH64_update(&state, &m->nnz, sizeof(m->nnz));
    XXH64_update(&state, m->row_ptr, (size_t)(m->nrows + 1) * sizeof(int32_t));
    if (m->nnz > 0) {
        XXH64_update(&state, m->col_idx, (size_t)m->nnz * sizeof(int32_t));
        for (int32_t i = 0; i < m->nnz; i++) {
            int64_t q = round_i64(m->values[i] * 1000000000.0);
            XXH64_update(&state, &q, sizeof(q));
        }
    }
    return XXH64_digest(&state);
}

static uint64_t verify_product_and_hash(uint64_t acc, const CsrMat *a, const CsrMat *b, const CsrMat *c) {
    /* Verify operator identity || (A*B)*x - A*(B*x) ||_2 via SIMD128 SpMV */
    double *x  = (double *)glorp_malloc((size_t)b->ncols * sizeof(double));
    double *bx = (double *)glorp_malloc((size_t)b->nrows * sizeof(double));
    double *abx = (double *)glorp_malloc((size_t)a->nrows * sizeof(double));
    double *cx  = (double *)glorp_malloc((size_t)c->nrows * sizeof(double));

    for (int32_t i = 0; i < b->ncols; i++) {
        x[i] = sin((double)i * 0.13 + 0.5) + 0.4 * cos((double)i * 0.29);
    }
    csr_spmv_simd(b, x, bx);
    csr_spmv_simd(a, bx, abx);
    csr_spmv_simd(c, x, cx);

    double err = vec_l2_diff_simd(cx, abx, c->nrows);
    double norm_c = vec_norm2_simd(cx, c->nrows);
    int64_t q_err = round_i64(err * 1e12);
    int64_t q_nrm = round_i64(norm_c * 1e8);

    uint64_t h = hash_csr(acc, c);
    h = glorp_fnv1a64_u64(h, (uint64_t)q_err);
    h = glorp_fnv1a64_u64(h, (uint64_t)q_nrm);
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t digest = glorp_fnv1a64_init();

    /* Case 1: 16x16 2D FEM 9-point matrix (256x256) * power-law graph matrix (256x256) */
    CsrMat a1 = gen_fem_9pt_2d(16, 16, 0x1111222233334444ULL);
    CsrMat b1 = gen_powerlaw_graph(256, 256, 6, 0x5555666677778888ULL);
    CsrMat c1 = spgemm_gustavson(&a1, &b1);
    digest = verify_product_and_hash(digest, &a1, &b1, &c1);

    /* Case 2: Galerkin-style transpose product C2 = C1 * A1^T */
    CsrMat a1_t = csr_transpose(&a1);
    CsrMat c2 = spgemm_gustavson(&c1, &a1_t);
    digest = verify_product_and_hash(digest, &c1, &a1_t, &c2);

    /* Case 3: Rectangular banded skew product (320 x 192) * (192 x 240) */
    CsrMat a2 = gen_banded_skew(320, 192, 5, 0x9999AAAABBBBCCCCULL);
    CsrMat b2 = gen_powerlaw_graph(192, 240, 5, 0xDDDDEEEEFFFF0001ULL);
    CsrMat c3 = spgemm_gustavson(&a2, &b2);
    digest = verify_product_and_hash(digest, &a2, &b2, &c3);

    return digest;
}
