#include "cur.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static void mgs_orthonormalize(Matrix *Q) {
    const size_t m = Q->rows;
    const size_t k = Q->cols;
    for (size_t j = 0; j < k; j++) {
        for (size_t prev = 0; prev < j; prev++) {
            double dot = 0.0;
            for (size_t i = 0; i < m; i++) {
                dot += Q->data[i * k + prev] * Q->data[i * k + j];
            }
            for (size_t i = 0; i < m; i++) {
                Q->data[i * k + j] -= dot * Q->data[i * k + prev];
            }
        }
        double norm_sq = 0.0;
        for (size_t i = 0; i < m; i++) {
            double v = Q->data[i * k + j];
            norm_sq += v * v;
        }
        double inv = (norm_sq > 1e-24) ? (1.0 / sqrt(norm_sq)) : 0.0;
        for (size_t i = 0; i < m; i++) {
            Q->data[i * k + j] *= inv;
        }
    }
}

/* Sample indices proportional to statistical leverage scores without replacement */
static void sample_by_leverage(
    const double *scores,
    size_t len,
    size_t count,
    size_t *out_idx,
    uint64_t *rng_state
) {
    uint8_t *used = (uint8_t *)glorp_calloc(len, 1);
    double *weights = (double *)glorp_malloc(len * sizeof(double));
    for (size_t i = 0; i < len; i++) {
        weights[i] = scores[i] + 1e-12;
    }

    for (size_t s = 0; s < count; s++) {
        double total = 0.0;
        for (size_t i = 0; i < len; i++) {
            if (!used[i]) total += weights[i];
        }
        double u = (double)(glorp_splitmix64(rng_state) >> 11) * (1.0 / (double)(1ULL << 53));
        double target = u * total;
        double cum = 0.0;
        size_t chosen = 0;
        for (size_t i = 0; i < len; i++) {
            if (used[i]) continue;
            chosen = i;
            cum += weights[i];
            if (cum >= target) break;
        }
        used[chosen] = 1;
        out_idx[s] = chosen;
    }

    /* Insertion sort indices for canonical ordering */
    for (size_t i = 1; i < count; i++) {
        size_t key = out_idx[i];
        size_t j = i;
        while (j > 0 && out_idx[j - 1] > key) {
            out_idx[j] = out_idx[j - 1];
            j--;
        }
        out_idx[j] = key;
    }

    glorp_free(weights);
    glorp_free(used);
}

CurResult cur_decompose(const Matrix *A, size_t target_rank, size_t c_count, size_t r_count, uint64_t seed) {
    const size_t m = A->rows;
    const size_t n = A->cols;
    const size_t p = (target_rank + 6 <= m && target_rank + 6 <= n)
                         ? (target_rank + 6)
                         : ((m < n) ? m : n);

    uint64_t rng = seed;

    /* 1. Randomized subspace power iteration for top-k singular subspaces */
    Matrix Omega = mat_alloc(n, p);
    for (size_t i = 0; i < n * p; i++) {
        double u1 = (double)(glorp_splitmix64(&rng) >> 11) * (1.0 / (double)(1ULL << 53));
        double u2 = (double)(glorp_splitmix64(&rng) >> 11) * (1.0 / (double)(1ULL << 53));
        Omega.data[i] = (u1 + u2 - 1.0) * 1.7320508;
    }

    Matrix Y = mat_alloc(m, p);
    Matrix Z = mat_alloc(n, p);
    mat_mul_relaxed(A, &Omega, &Y);
    mgs_orthonormalize(&Y);

    for (int it = 0; it < 2; it++) {
        mat_mul_at_b_relaxed(A, &Y, &Z);
        mgs_orthonormalize(&Z);
        mat_mul_relaxed(A, &Z, &Y);
        mgs_orthonormalize(&Y);
    }

    /* 2. Small sketch B = Y^T * A (p x n) and eigendecomposition of B * B^T (p x p) */
    Matrix B = mat_alloc(p, n);
    mat_mul_at_b_relaxed(&Y, A, &B);

    Matrix G_left = mat_alloc(p, p);
    mat_mul_a_bt_relaxed(&B, &B, &G_left);
    double *evals = (double *)glorp_malloc(p * sizeof(double));
    Matrix U_small = mat_alloc(p, p);
    jacobi_sym_eigen(&G_left, evals, &U_small, 35);

    /* Left singular vectors U_k = Y * U_small[:, 0..k] */
    Matrix U_full = mat_alloc(m, p);
    mat_mul_relaxed(&Y, &U_small, &U_full);

    /* Right singular vectors V_k = B^T * U_small * Sigma^{-1} */
    Matrix BtU = mat_alloc(n, p);
    mat_mul_at_b_relaxed(&B, &U_small, &BtU);
    for (size_t i = 0; i < n; i++) {
        for (size_t j = 0; j < target_rank; j++) {
            double sig = (evals[j] > 1e-18) ? sqrt(evals[j]) : 1e-9;
            BtU.data[i * p + j] /= sig;
        }
    }

    /* 3. Compute normalized row and column leverage scores */
    double *col_lev = (double *)glorp_calloc(n, sizeof(double));
    double *row_lev = (double *)glorp_calloc(m, sizeof(double));
    for (size_t j = 0; j < n; j++) {
        double s = 0.0;
        for (size_t t = 0; t < target_rank; t++) {
            double v = BtU.data[j * p + t];
            s += v * v;
        }
        col_lev[j] = s / (double)target_rank;
    }
    for (size_t i = 0; i < m; i++) {
        double s = 0.0;
        for (size_t t = 0; t < target_rank; t++) {
            double u = U_full.data[i * p + t];
            s += u * u;
        }
        row_lev[i] = s / (double)target_rank;
    }

    /* 4. Sample column subset C and row subset R by leverage scores */
    CurResult res;
    res.c_count = c_count;
    res.r_count = r_count;
    res.col_idx = (size_t *)glorp_malloc(c_count * sizeof(size_t));
    res.row_idx = (size_t *)glorp_malloc(r_count * sizeof(size_t));
    sample_by_leverage(col_lev, n, c_count, res.col_idx, &rng);
    sample_by_leverage(row_lev, m, r_count, res.row_idx, &rng);

    res.C = mat_alloc(m, c_count);
    for (size_t i = 0; i < m; i++) {
        for (size_t jc = 0; jc < c_count; jc++) {
            res.C.data[i * c_count + jc] = A->data[i * n + res.col_idx[jc]];
        }
    }

    res.R = mat_alloc(r_count, n);
    for (size_t ir = 0; ir < r_count; ir++) {
        memcpy(res.R.data + ir * n, A->data + res.row_idx[ir] * n, n * sizeof(double));
    }

    /* 5. Optimal core U = C^+ * A * R^+ */
    Matrix C_pinv = mat_alloc(c_count, m);
    Matrix R_pinv = mat_alloc(n, r_count);
    mat_pinv_svd(&res.C, &C_pinv, 1e-6);
    mat_pinv_svd(&res.R, &R_pinv, 1e-6);

    Matrix CA = mat_alloc(c_count, n);
    res.U = mat_alloc(c_count, r_count);
    mat_mul_relaxed(&C_pinv, A, &CA);
    mat_mul_relaxed(&CA, &R_pinv, &res.U);

    /* Reconstruction A_hat = C * U * R */
    Matrix CU = mat_alloc(m, r_count);
    Matrix A_hat = mat_alloc(m, n);
    mat_mul_relaxed(&res.C, &res.U, &CU);
    mat_mul_relaxed(&CU, &res.R, &A_hat);

    double norm_a = mat_frob_norm_relaxed(A);
    res.rel_err_cur = mat_diff_frob_norm_relaxed(A, &A_hat) / (norm_a > 1e-12 ? norm_a : 1.0);

    /* Also compute skeleton intersection W^+ = (A[I, J])^+ and its reconstruction error */
    Matrix W = mat_alloc(r_count, c_count);
    for (size_t ir = 0; ir < r_count; ir++) {
        for (size_t jc = 0; jc < c_count; jc++) {
            W.data[ir * c_count + jc] = A->data[res.row_idx[ir] * n + res.col_idx[jc]];
        }
    }
    Matrix W_pinv = mat_alloc(c_count, r_count);
    mat_pinv_svd(&W, &W_pinv, 1e-4);
    mat_mul_relaxed(&res.C, &W_pinv, &CU);
    mat_mul_relaxed(&CU, &res.R, &A_hat);
    res.rel_err_skel = mat_diff_frob_norm_relaxed(A, &A_hat) / (norm_a > 1e-12 ? norm_a : 1.0);

    glorp_free(W_pinv.data);
    glorp_free(W.data);
    glorp_free(A_hat.data);
    glorp_free(CU.data);
    glorp_free(CA.data);
    glorp_free(R_pinv.data);
    glorp_free(C_pinv.data);
    glorp_free(row_lev);
    glorp_free(col_lev);
    glorp_free(BtU.data);
    glorp_free(U_full.data);
    glorp_free(U_small.data);
    glorp_free(evals);
    glorp_free(G_left.data);
    glorp_free(B.data);
    glorp_free(Z.data);
    glorp_free(Y.data);
    glorp_free(Omega.data);

    return res;
}
