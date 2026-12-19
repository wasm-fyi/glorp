#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "bsr.h"
#include "glorp_shim.h"

static float fabs_f(float x) { return x < 0.0f ? -x : x; }

uint64_t benchmark(void) {
    glorp_heap_reset();

    Bsr4Matrix A;
    /* 28x28 block grid = 784 block rows = 3136 scalar DOFs */
    bsr4_assemble_elasticity(&A, 28, 28, 24.0f, 0.28f);
    if (!bsr4_invert_diag_blocks(&A)) {
        return 0xDEAD0001ULL;
    }

    const int32_t n = A.n_block_rows * BSR_BLOCK_DIM;
    const size_t vec_bytes = (size_t)n * sizeof(float);

    float *x = (float *)bsr_alloc_aligned16(vec_bytes);
    float *b = (float *)bsr_alloc_aligned16(vec_bytes);
    float *y_simd = (float *)bsr_alloc_aligned16(vec_bytes);
    float *y_ref = (float *)bsr_alloc_aligned16(vec_bytes);
    float *r = (float *)bsr_alloc_aligned16(vec_bytes);
    float *r_hat = (float *)bsr_alloc_aligned16(vec_bytes);
    float *p = (float *)bsr_alloc_aligned16(vec_bytes);
    float *p_hat = (float *)bsr_alloc_aligned16(vec_bytes);
    float *s = (float *)bsr_alloc_aligned16(vec_bytes);
    float *s_hat = (float *)bsr_alloc_aligned16(vec_bytes);
    float *v = (float *)bsr_alloc_aligned16(vec_bytes);
    float *t = (float *)bsr_alloc_aligned16(vec_bytes);

    for (int32_t i = 0; i < n; ++i) {
        float fi = (float)i / (float)n;
        x[i] = sinf(12.56637f * fi) + 0.35f * cosf(25.13274f * fi + (float)(i & 3));
        b[i] = cosf(6.283185f * fi) + 0.2f * (float)((i & 3) - 1);
        y_simd[i] = 0.25f * b[i];
        y_ref[i] = y_simd[i];
    }

    /* 1. Cross-check 4x4 SIMD register-tiled SpMV against scalar SpMV */
    bsr4_spmv_simd(&A, 1.35f, x, -0.40f, y_simd);
    bsr4_spmv_scalar(&A, 1.35f, x, -0.40f, y_ref);

    float max_diff = 0.0f;
    for (int32_t i = 0; i < n; ++i) {
        float d = fabs_f(y_simd[i] - y_ref[i]);
        if (d > max_diff) max_diff = d;
    }
    if (!(max_diff < 1e-4f)) {
        return 0xDEAD0002ULL;
    }

    /* 2. Repeated BSR-4x4 SpMV sweep (normalized power/Chebyshev-style sequence) */
    memcpy(y_ref, x, vec_bytes);
    for (int sweep = 0; sweep < 16; ++sweep) {
        bsr4_spmv_simd(&A, 0.035f, y_ref, 0.0f, y_simd);
        bsr4_spmv_simd(&A, 0.035f, y_simd, 0.15f, y_ref);
    }

    /* 3. Block-Jacobi Preconditioned BiCGSTAB solve: A * sol = b */
    memset(x, 0, vec_bytes);
    memcpy(r, b, vec_bytes);
    memcpy(r_hat, b, vec_bytes);
    memset(p, 0, vec_bytes);
    memset(v, 0, vec_bytes);

    float rho = 1.0f, alpha_cg = 1.0f, omega = 1.0f;
    float b_norm = sqrtf(bsr4_vec_dot_simd(b, b, n));
    if (b_norm < 1e-12f) b_norm = 1.0f;

    int32_t iters = 0;
    for (int iter = 0; iter < 40; ++iter) {
        float rho_new = bsr4_vec_dot_simd(r_hat, r, n);
        if (fabs_f(rho_new) < 1e-24f) break;
        if (iter == 0) {
            memcpy(p, r, vec_bytes);
        } else {
            float beta = (rho_new / rho) * (alpha_cg / omega);
            for (int32_t i = 0; i < n; ++i) {
                p[i] = r[i] + beta * (p[i] - omega * v[i]);
            }
        }
        bsr4_apply_diag_inv_simd(&A, p, p_hat);
        bsr4_spmv_simd(&A, 1.0f, p_hat, 0.0f, v);
        float denom = bsr4_vec_dot_simd(r_hat, v, n);
        if (fabs_f(denom) < 1e-24f) break;
        alpha_cg = rho_new / denom;

        for (int32_t i = 0; i < n; ++i) {
            s[i] = r[i] - alpha_cg * v[i];
        }
        float s_norm = sqrtf(bsr4_vec_dot_simd(s, s, n));
        if (s_norm / b_norm < 1e-5f) {
            bsr4_vec_axpy_simd(x, alpha_cg, p_hat, n);
            iters = iter + 1;
            break;
        }

        bsr4_apply_diag_inv_simd(&A, s, s_hat);
        bsr4_spmv_simd(&A, 1.0f, s_hat, 0.0f, t);
        float tt = bsr4_vec_dot_simd(t, t, n);
        if (tt < 1e-24f) break;
        omega = bsr4_vec_dot_simd(t, s, n) / tt;

        bsr4_vec_axpy_simd(x, alpha_cg, p_hat, n);
        bsr4_vec_axpy_simd(x, omega, s_hat, n);
        for (int32_t i = 0; i < n; ++i) {
            r[i] = s[i] - omega * t[i];
        }
        rho = rho_new;
        iters = iter + 1;
        float r_norm = sqrtf(bsr4_vec_dot_simd(r, r, n));
        if (r_norm / b_norm < 1e-5f) break;
    }

    /* Verify final residual ||b - A*x|| / ||b|| */
    bsr4_spmv_simd(&A, 1.0f, x, 0.0f, v);
    float res2 = 0.0f;
    for (int32_t i = 0; i < n; ++i) {
        float d = b[i] - v[i];
        res2 += d * d;
    }
    float rel_res = sqrtf(res2) / b_norm;
    if (!(rel_res < 1e-4f)) {
        return 0xDEAD0003ULL;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, (uint64_t)A.nnz_blocks);
    h = glorp_fnv1a64_u64(h, (uint64_t)iters);

    for (int32_t i = 0; i < n; ++i) {
        float q1 = x[i] * 100000.0f;
        float q2 = y_ref[i] * 10000.0f;
        if (q1 > 1e9f) q1 = 1e9f;
        if (q1 < -1e9f) q1 = -1e9f;
        if (q2 > 1e9f) q2 = 1e9f;
        if (q2 < -1e9f) q2 = -1e9f;
        h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)q1);
        h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)q2);
    }

    return h;
}
