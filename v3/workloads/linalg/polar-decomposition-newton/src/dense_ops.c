#include "polar.h"
#include "glorp_shim.h"
#include "math.h"
#include "string.h"
#include <wasm_simd128.h>

PolarWorkspace *polar_workspace_create(int32_t n, int32_t max_iters) {
    PolarWorkspace *ws = (PolarWorkspace *)glorp_malloc(sizeof(PolarWorkspace));
    size_t nn = (size_t)n * (size_t)n * sizeof(double);
    ws->n = n;
    ws->X = (double *)glorp_malloc(nn);
    ws->X_invT = (double *)glorp_malloc(nn);
    ws->G = (double *)glorp_malloc(nn);
    ws->T = (double *)glorp_malloc(nn);
    ws->LU = (double *)glorp_malloc(nn);
    ws->piv = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    ws->frob_hist = (double *)glorp_malloc((size_t)max_iters * sizeof(double));
    ws->hist_len = 0;
    return ws;
}

/* C = A * B using relaxed-SIMD f64x2 FMA over row j */
void mat_mul(int32_t n, const double *A, const double *B, double *C) {
    for (int32_t i = 0; i < n; i++) {
        double *ci = C + (size_t)i * (size_t)n;
        for (int32_t j = 0; j < n; j++) ci[j] = 0.0;
        for (int32_t k = 0; k < n; k++) {
            v128_t va = wasm_f64x2_splat(A[(size_t)i * (size_t)n + (size_t)k]);
            const double *bk = B + (size_t)k * (size_t)n;
            int32_t j = 0;
            for (; j + 2 <= n; j += 2) {
                v128_t vc = wasm_v128_load(ci + j);
                v128_t vb = wasm_v128_load(bk + j);
                vc = wasm_f64x2_relaxed_madd(va, vb, vc);
                wasm_v128_store(ci + j, vc);
            }
            for (; j < n; j++) {
                ci[j] += A[(size_t)i * (size_t)n + (size_t)k] * bk[j];
            }
        }
    }
}

/* C = A^T * B using relaxed-SIMD f64x2 FMA */
void mat_mul_tn(int32_t n, const double *A, const double *B, double *C) {
    for (int32_t i = 0; i < n; i++) {
        double *ci = C + (size_t)i * (size_t)n;
        for (int32_t j = 0; j < n; j++) ci[j] = 0.0;
        for (int32_t k = 0; k < n; k++) {
            v128_t va = wasm_f64x2_splat(A[(size_t)k * (size_t)n + (size_t)i]);
            const double *bk = B + (size_t)k * (size_t)n;
            int32_t j = 0;
            for (; j + 2 <= n; j += 2) {
                v128_t vc = wasm_v128_load(ci + j);
                v128_t vb = wasm_v128_load(bk + j);
                vc = wasm_f64x2_relaxed_madd(va, vb, vc);
                wasm_v128_store(ci + j, vc);
            }
            for (; j < n; j++) {
                ci[j] += A[(size_t)k * (size_t)n + (size_t)i] * bk[j];
            }
        }
    }
}

void mat_symmetrize(int32_t n, double *H) {
    for (int32_t i = 0; i < n; i++) {
        for (int32_t j = i + 1; j < n; j++) {
            double s = 0.5 * (H[(size_t)i * n + j] + H[(size_t)j * n + i]);
            H[(size_t)i * n + j] = s;
            H[(size_t)j * n + i] = s;
        }
    }
}

double mat_frob_norm(int32_t n, const double *A) {
    size_t nn = (size_t)n * (size_t)n;
    v128_t vsum = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 2 <= nn; i += 2) {
        v128_t va = wasm_v128_load(A + i);
        vsum = wasm_f64x2_relaxed_madd(va, va, vsum);
    }
    double sum = wasm_f64x2_extract_lane(vsum, 0) + wasm_f64x2_extract_lane(vsum, 1);
    for (; i < nn; i++) sum += A[i] * A[i];
    return sqrt(sum);
}

double mat_frob_diff(int32_t n, const double *A, const double *B) {
    size_t nn = (size_t)n * (size_t)n;
    v128_t vsum = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 2 <= nn; i += 2) {
        v128_t d = wasm_f64x2_sub(wasm_v128_load(A + i), wasm_v128_load(B + i));
        vsum = wasm_f64x2_relaxed_madd(d, d, vsum);
    }
    double sum = wasm_f64x2_extract_lane(vsum, 0) + wasm_f64x2_extract_lane(vsum, 1);
    for (; i < nn; i++) {
        double d = A[i] - B[i];
        sum += d * d;
    }
    return sqrt(sum);
}

void mat_norms_1_inf(int32_t n, const double *A, double *norm1, double *norm_inf) {
    double max_row = 0.0;
    double *col_sums = (double *)glorp_calloc((size_t)n, sizeof(double));
    for (int32_t i = 0; i < n; i++) {
        double rsum = 0.0;
        const double *ai = A + (size_t)i * (size_t)n;
        for (int32_t j = 0; j < n; j++) {
            double v = fabs(ai[j]);
            rsum += v;
            col_sums[j] += v;
        }
        if (rsum > max_row) max_row = rsum;
    }
    double max_col = 0.0;
    for (int32_t j = 0; j < n; j++) {
        if (col_sums[j] > max_col) max_col = col_sums[j];
    }
    glorp_free(col_sums);
    *norm1 = max_col;
    *norm_inf = max_row;
}

/* Compute invT = A^{-T} via partial-pivoted LU factorization and multi-RHS solves */
int32_t mat_invert_transpose(int32_t n, const double *A, double *invT, double *LU, int32_t *piv) {
    memcpy(LU, A, (size_t)n * (size_t)n * sizeof(double));
    for (int32_t i = 0; i < n; i++) piv[i] = i;

    for (int32_t k = 0; k < n; k++) {
        int32_t p = k;
        double maxv = fabs(LU[(size_t)k * n + k]);
        for (int32_t i = k + 1; i < n; i++) {
            double v = fabs(LU[(size_t)i * n + k]);
            if (v > maxv) {
                maxv = v;
                p = i;
            }
        }
        if (maxv < 1e-15) return -1;
        if (p != k) {
            int32_t tmp_p = piv[k]; piv[k] = piv[p]; piv[p] = tmp_p;
            double *rk = LU + (size_t)k * n;
            double *rp = LU + (size_t)p * n;
            for (int32_t j = 0; j < n; j++) {
                double t = rk[j]; rk[j] = rp[j]; rp[j] = t;
            }
        }
        double inv_akk = 1.0 / LU[(size_t)k * n + k];
        const double *rk = LU + (size_t)k * n;
        for (int32_t i = k + 1; i < n; i++) {
            double *ri = LU + (size_t)i * n;
            double factor = ri[k] * inv_akk;
            ri[k] = factor;
            v128_t vf = wasm_f64x2_splat(factor);
            int32_t j = k + 1;
            for (; j + 2 <= n; j += 2) {
                v128_t v_ri = wasm_v128_load(ri + j);
                v128_t v_rk = wasm_v128_load(rk + j);
                v_ri = wasm_f64x2_relaxed_nmadd(vf, v_rk, v_ri);
                wasm_v128_store(ri + j, v_ri);
            }
            for (; j < n; j++) {
                ri[j] -= factor * rk[j];
            }
        }
    }

    double *col = (double *)glorp_malloc((size_t)n * sizeof(double));
    for (int32_t rhs = 0; rhs < n; rhs++) {
        for (int32_t i = 0; i < n; i++) col[i] = (piv[i] == rhs) ? 1.0 : 0.0;
        for (int32_t i = 0; i < n; i++) {
            double s = col[i];
            const double *ri = LU + (size_t)i * n;
            for (int32_t j = 0; j < i; j++) s -= ri[j] * col[j];
            col[i] = s;
        }
        for (int32_t i = n - 1; i >= 0; i--) {
            double s = col[i];
            const double *ri = LU + (size_t)i * n;
            for (int32_t j = i + 1; j < n; j++) s -= ri[j] * col[j];
            col[i] = s / ri[i];
        }
        /* Store into row rhs of invT so invT[rhs, i] = (A^{-1})[i, rhs] = (A^{-T})[rhs, i] */
        double *row_out = invT + (size_t)rhs * n;
        for (int32_t i = 0; i < n; i++) row_out[i] = col[i];
    }
    glorp_free(col);
    return 0;
}
