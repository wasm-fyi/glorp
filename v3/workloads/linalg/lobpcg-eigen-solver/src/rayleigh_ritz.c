#include "lobpcg.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

/* Computes G = A^T * B where A is n x ma and B is n x mb (column-major). */
void block_gram(const double *A, const double *B, double *G, int n, int ma, int mb) {
    v128_t mask = wasm_i64x2_splat(-1LL);
    for (int i = 0; i < ma; i++) {
        const double *ai = A + (size_t)i * (size_t)n;
        for (int j = 0; j < mb; j++) {
            const double *bj = B + (size_t)j * (size_t)n;
            v128_t acc = wasm_f64x2_splat(0.0);
            int r = 0;
            for (; r + 1 < n; r += 2) {
                v128_t va = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&ai[r]), wasm_f64x2_splat(0.0), mask);
                v128_t vb = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&bj[r]), wasm_f64x2_splat(0.0), mask);
                acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
            }
            double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            if (r < n) sum += ai[r] * bj[r];
            G[i * mb + j] = sum;
        }
    }
}

/* Computes Y = S * C where S is n x m (col-major) and C is m x k (row-major m x k). */
void block_lincomb(const double *S, const double *C, double *Y, int n, int m, int k) {
    v128_t mask = wasm_i64x2_splat(-1LL);
    for (int j = 0; j < k; j++) {
        double *yj = Y + (size_t)j * (size_t)n;
        for (int r = 0; r < n; r++) yj[r] = 0.0;
        for (int p = 0; p < m; p++) {
            double coeff = C[p * k + j];
            if (coeff == 0.0) continue;
            const double *sp = S + (size_t)p * (size_t)n;
            v128_t vc = wasm_f64x2_splat(coeff);
            int r = 0;
            for (; r + 1 < n; r += 2) {
                v128_t vs = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&sp[r]), wasm_f64x2_splat(0.0), mask);
                v128_t vy = wasm_v128_load(&yj[r]);
                wasm_v128_store(&yj[r], wasm_f64x2_add(vy, wasm_f64x2_mul(vc, vs)));
            }
            if (r < n) yj[r] += coeff * sp[r];
        }
    }
}

/* Cholesky factorization G = L * L^T (m <= 24, row-major).
 * Verifies pivot positivity via Wasm 3.0 exception guard exn_chol_verify.
 * Returns 1 on success, -1 on non-SPD detection.
 */
int cholesky_factor(double *G, double *L, int m) {
    double piv_diag[24];
    for (int i = 0; i < m * m; i++) L[i] = 0.0;

    for (int i = 0; i < m; i++) {
        for (int j = 0; j <= i; j++) {
            double s = G[i * m + j];
            for (int t = 0; t < j; t++) {
                s -= L[i * m + t] * L[j * m + t];
            }
            if (i == j) {
                piv_diag[i] = s;
                if (s <= 1e-14) {
                    /* Trigger Wasm 3.0 exception tag check & recovery counter */
                    (void)exn_chol_verify(piv_diag, i + 1);
                    return -1;
                }
                L[i * m + i] = sqrt(s);
            } else {
                L[i * m + j] = s / L[j * m + j];
            }
        }
    }
    if (exn_chol_verify(piv_diag, m) < 0) {
        return -1;
    }
    return 1;
}

/* Solves L^T * X = B in place where L is m x m lower-triangular and B is m x cols (row-major). */
void tri_solve_lower_T(const double *L, double *B, int m, int cols) {
    for (int c = 0; c < cols; c++) {
        for (int i = m - 1; i >= 0; i--) {
            double s = B[i * cols + c];
            for (int j = i + 1; j < m; j++) {
                s -= L[j * m + i] * B[j * cols + c];
            }
            B[i * cols + c] = s / L[i * m + i];
        }
    }
}

/* Computes H_ortho = L^{-1} * H * L^{-T} in place (m x m symmetric row-major). */
void tri_solve_lower_left(const double *L, double *H, int m) {
    /* First solve L * Y = H (column by column of H) */
    for (int c = 0; c < m; c++) {
        for (int i = 0; i < m; i++) {
            double s = H[i * m + c];
            for (int j = 0; j < i; j++) {
                s -= L[i * m + j] * H[j * m + c];
            }
            H[i * m + c] = s / L[i * m + i];
        }
    }
    /* Next solve Y * L^{-T} = (L^{-1} * Y^T)^T -> row by row */
    for (int r = 0; r < m; r++) {
        for (int i = 0; i < m; i++) {
            double s = H[r * m + i];
            for (int j = 0; j < i; j++) {
                s -= L[i * m + j] * H[r * m + j];
            }
            H[r * m + i] = s / L[i * m + i];
        }
    }
    /* Symmetrize */
    for (int i = 0; i < m; i++) {
        for (int j = i + 1; j < m; j++) {
            double avg = 0.5 * (H[i * m + j] + H[j * m + i]);
            H[i * m + j] = avg;
            H[j * m + i] = avg;
        }
    }
}

/* Cyclic Jacobi symmetric eigensolver for small m x m matrix A (row-major).
 * Outputs sorted ascending eigenvalues `eigvals[0..m-1]` and eigenvectors in columns of V (m x m row-major).
 */
void jacobi_sym_eig(double *A, double *V, double *eigvals, int m) {
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < m; j++) {
            V[i * m + j] = (i == j) ? 1.0 : 0.0;
        }
    }

    for (int sweep = 0; sweep < 40; sweep++) {
        double off = 0.0;
        for (int p = 0; p < m - 1; p++) {
            for (int q = p + 1; q < m; q++) {
                off += fabs(A[p * m + q]);
            }
        }
        if (off < 1e-13) break;

        for (int p = 0; p < m - 1; p++) {
            for (int q = p + 1; q < m; q++) {
                double apq = A[p * m + q];
                if (fabs(apq) < 1e-15) continue;
                double app = A[p * m + p];
                double aqq = A[q * m + q];
                double tau = (aqq - app) / (2.0 * apq);
                double t = (tau >= 0.0)
                    ? (1.0 / (tau + sqrt(1.0 + tau * tau)))
                    : (-1.0 / (-tau + sqrt(1.0 + tau * tau)));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;

                A[p * m + p] = app - t * apq;
                A[q * m + q] = aqq + t * apq;
                A[p * m + q] = 0.0;
                A[q * m + p] = 0.0;

                for (int r = 0; r < m; r++) {
                    if (r == p || r == q) continue;
                    double arp = A[r * m + p];
                    double arq = A[r * m + q];
                    A[r * m + p] = c * arp - s * arq;
                    A[p * m + r] = A[r * m + p];
                    A[r * m + q] = s * arp + c * arq;
                    A[q * m + r] = A[r * m + q];
                }
                for (int r = 0; r < m; r++) {
                    double vrp = V[r * m + p];
                    double vrq = V[r * m + q];
                    V[r * m + p] = c * vrp - s * vrq;
                    V[r * m + q] = s * vrp + c * vrq;
                }
            }
        }
    }

    for (int i = 0; i < m; i++) eigvals[i] = A[i * m + i];

    /* Sort eigenvalues ascending and permute columns of V */
    for (int i = 0; i < m - 1; i++) {
        int best = i;
        for (int j = i + 1; j < m; j++) {
            if (eigvals[j] < eigvals[best]) best = j;
        }
        if (best != i) {
            double tmp = eigvals[i];
            eigvals[i] = eigvals[best];
            eigvals[best] = tmp;
            for (int r = 0; r < m; r++) {
                double tv = V[r * m + i];
                V[r * m + i] = V[r * m + best];
                V[r * m + best] = tv;
            }
        }
    }
}

/* Cholesky-based orthonormalization of X (n x k), falling back to Modified Gram-Schmidt if ill-conditioned */
int ortho_block_cholesky(double *X, int n, int k) {
    double G[64], L[64];
    block_gram(X, X, G, n, k, k);
    if (cholesky_factor(G, L, k) > 0) {
        double invL[64];
        for (int i = 0; i < k * k; i++) invL[i] = 0.0;
        for (int i = 0; i < k; i++) invL[i * k + i] = 1.0;
        tri_solve_lower_T(L, invL, k, k);
        double *tmp = (double *)glorp_malloc((size_t)n * (size_t)k * sizeof(double));
        block_lincomb(X, invL, tmp, n, k, k);
        for (int i = 0; i < n * k; i++) X[i] = tmp[i];
        return 1;
    }
    /* Modified Gram-Schmidt fallback */
    for (int j = 0; j < k; j++) {
        double *xj = X + (size_t)j * (size_t)n;
        for (int i = 0; i < j; i++) {
            const double *xi = X + (size_t)i * (size_t)n;
            double dot = 0.0;
            for (int r = 0; r < n; r++) dot += xi[r] * xj[r];
            for (int r = 0; r < n; r++) xj[r] -= dot * xi[r];
        }
        double nrm = 0.0;
        for (int r = 0; r < n; r++) nrm += xj[r] * xj[r];
        nrm = sqrt(nrm);
        if (nrm > 1e-14) {
            for (int r = 0; r < n; r++) xj[r] /= nrm;
        }
    }
    return 0;
}
