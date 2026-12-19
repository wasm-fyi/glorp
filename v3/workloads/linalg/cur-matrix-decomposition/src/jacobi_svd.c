#include "cur.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

/* Classical cyclic Jacobi symmetric eigendecomposition: S = V * diag(evals) * V^T */
void jacobi_sym_eigen(const Matrix *S, double *evals, Matrix *V, int max_sweeps) {
    const size_t n = S->rows;
    double *A = (double *)glorp_malloc(n * n * sizeof(double));
    memcpy(A, S->data, n * n * sizeof(double));

    memset(V->data, 0, n * n * sizeof(double));
    for (size_t i = 0; i < n; i++) {
        V->data[i * n + i] = 1.0;
    }

    for (int sweep = 0; sweep < max_sweeps; sweep++) {
        double off_diag = 0.0;
        for (size_t p = 0; p < n; p++) {
            for (size_t q = p + 1; q < n; q++) {
                double apq = A[p * n + q];
                off_diag += apq * apq;
            }
        }
        if (off_diag < 1e-26) break;

        for (size_t p = 0; p < n; p++) {
            for (size_t q = p + 1; q < n; q++) {
                double apq = A[p * n + q];
                if (fabs(apq) < 1e-16) continue;

                double app = A[p * n + p];
                double aqq = A[q * n + q];
                double tau = (aqq - app) / (2.0 * apq);
                double t;
                if (tau >= 0.0) {
                    t = 1.0 / (tau + sqrt(1.0 + tau * tau));
                } else {
                    t = -1.0 / (-tau + sqrt(1.0 + tau * tau));
                }
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;

                A[p * n + p] = app - t * apq;
                A[q * n + q] = aqq + t * apq;
                A[p * n + q] = 0.0;
                A[q * n + p] = 0.0;

                for (size_t r = 0; r < n; r++) {
                    if (r == p || r == q) continue;
                    double arp = A[r * n + p];
                    double arq = A[r * n + q];
                    double nrp = c * arp - s * arq;
                    double nrq = s * arp + c * arq;
                    A[r * n + p] = nrp;
                    A[p * n + r] = nrp;
                    A[r * n + q] = nrq;
                    A[q * n + r] = nrq;
                }

                for (size_t r = 0; r < n; r++) {
                    double vrp = V->data[r * n + p];
                    double vrq = V->data[r * n + q];
                    V->data[r * n + p] = c * vrp - s * vrq;
                    V->data[r * n + q] = s * vrp + c * vrq;
                }
            }
        }
    }

    for (size_t i = 0; i < n; i++) {
        evals[i] = A[i * n + i];
    }

    /* Sort eigenvalues descending along with eigenvectors */
    for (size_t i = 0; i < n; i++) {
        size_t best = i;
        for (size_t j = i + 1; j < n; j++) {
            if (evals[j] > evals[best]) best = j;
        }
        if (best != i) {
            double tmp = evals[i];
            evals[i] = evals[best];
            evals[best] = tmp;
            for (size_t r = 0; r < n; r++) {
                double tv = V->data[r * n + i];
                V->data[r * n + i] = V->data[r * n + best];
                V->data[r * n + best] = tv;
            }
        }
    }

    glorp_free(A);
}

/* Computes Moore-Penrose pseudoinverse A^+ (n x m) for A (m x n) */
void mat_pinv_svd(const Matrix *A, Matrix *A_pinv, double rel_tol) {
    const size_t m = A->rows;
    const size_t n = A->cols;

    if (m >= n) {
        /* G = A^T * A (n x n) */
        Matrix G = mat_alloc(n, n);
        mat_mul_at_b_relaxed(A, A, &G);

        double *evals = (double *)glorp_malloc(n * sizeof(double));
        Matrix V = mat_alloc(n, n);
        jacobi_sym_eigen(&G, evals, &V, 40);

        double max_ev = (evals[0] > 0.0) ? evals[0] : 0.0;
        double thresh = (rel_tol * rel_tol) * max_ev;

        /* A^+ = V * Sigma^{-2} * V^T * A^T */
        Matrix V_scaled = mat_alloc(n, n);
        for (size_t i = 0; i < n; i++) {
            for (size_t j = 0; j < n; j++) {
                double inv_ev = (evals[j] > thresh && evals[j] > 1e-18) ? (1.0 / evals[j]) : 0.0;
                V_scaled.data[i * n + j] = V.data[i * n + j] * inv_ev;
            }
        }
        Matrix P = mat_alloc(n, n);
        mat_mul_a_bt_relaxed(&V_scaled, &V, &P);
        mat_mul_a_bt_relaxed(&P, A, A_pinv);

        glorp_free(P.data);
        glorp_free(V_scaled.data);
        glorp_free(V.data);
        glorp_free(evals);
        glorp_free(G.data);
    } else {
        /* G = A * A^T (m x m) */
        Matrix G = mat_alloc(m, m);
        mat_mul_a_bt_relaxed(A, A, &G);

        double *evals = (double *)glorp_malloc(m * sizeof(double));
        Matrix U = mat_alloc(m, m);
        jacobi_sym_eigen(&G, evals, &U, 40);

        double max_ev = (evals[0] > 0.0) ? evals[0] : 0.0;
        double thresh = (rel_tol * rel_tol) * max_ev;

        /* A^+ = A^T * U * Sigma^{-2} * U^T */
        Matrix U_scaled = mat_alloc(m, m);
        for (size_t i = 0; i < m; i++) {
            for (size_t j = 0; j < m; j++) {
                double inv_ev = (evals[j] > thresh && evals[j] > 1e-18) ? (1.0 / evals[j]) : 0.0;
                U_scaled.data[i * m + j] = U.data[i * m + j] * inv_ev;
            }
        }
        Matrix P = mat_alloc(m, m);
        mat_mul_a_bt_relaxed(&U_scaled, &U, &P);
        mat_mul_at_b_relaxed(A, &P, A_pinv);

        glorp_free(P.data);
        glorp_free(U_scaled.data);
        glorp_free(U.data);
        glorp_free(evals);
        glorp_free(G.data);
    }
}
