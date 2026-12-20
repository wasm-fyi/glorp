#include "mgs.h"
#include <math.h>

static double dot_col(const double *u, const double *v, size_t m) {
    double s = 0.0;
    for (size_t i = 0; i < m; i++) s += u[i] * v[i];
    return s;
}

void mgs_factor(const double *A, size_t m, size_t n, int passes, double *Q, double *R) {
    for (size_t i = 0; i < m * n; i++) Q[i] = A[i];
    for (size_t i = 0; i < n * n; i++) R[i] = 0.0;

    for (size_t k = 0; k < n; k++) {
        double *qk = Q + k * m;

        /* Reorthogonalization pass(es) against prior columns 0..k-1 */
        for (int pass = 0; pass < passes; pass++) {
            for (size_t j = 0; j < k; j++) {
                const double *qj = Q + j * m;
                double r_jk = dot_col(qj, qk, m);
                R[j * n + k] += r_jk;
                for (size_t i = 0; i < m; i++) {
                    qk[i] -= r_jk * qj[i];
                }
            }
        }

        /* Normalize column k */
        double nrm = sqrt(dot_col(qk, qk, m));
        R[k * n + k] = nrm;
        if (nrm > 1.0e-30) {
            double inv = 1.0 / nrm;
            for (size_t i = 0; i < m; i++) qk[i] *= inv;
        }
    }
}

void mgs_solve_lstsq(const double *Q, const double *R, size_t m, size_t n, const double *b, double *x, double *work) {
    /* work = Q^T * b */
    for (size_t j = 0; j < n; j++) {
        work[j] = dot_col(Q + j * m, b, m);
    }
    /* Back-substitution R * x = work */
    for (size_t ii = n; ii > 0; ii--) {
        size_t i = ii - 1;
        double s = work[i];
        for (size_t j = i + 1; j < n; j++) {
            s -= R[i * n + j] * x[j];
        }
        double diag = R[i * n + i];
        x[i] = fabs(diag) > 1.0e-18 ? s / diag : 0.0;
    }
}

void mgs_verify(const double *A, const double *Q, const double *R, size_t m, size_t n, const double *b, const double *x, QrMetrics *out) {
    /* 1. Orthogonality loss ||I - Q^T Q||_F */
    double orth_sq = 0.0;
    for (size_t i = 0; i < n; i++) {
        for (size_t j = 0; j < n; j++) {
            double d = dot_col(Q + i * m, Q + j * m, m) - (i == j ? 1.0 : 0.0);
            orth_sq += d * d;
        }
    }
    out->ortho_loss = sqrt(orth_sq);

    /* 2. Factorization residual ||A - Q R||_F / ||A||_F */
    double err_sq = 0.0, ref_sq = 0.0;
    for (size_t j = 0; j < n; j++) {
        const double *aj = A + j * m;
        for (size_t i = 0; i < m; i++) {
            double qr_ij = 0.0;
            for (size_t k = 0; k <= j; k++) {
                qr_ij += Q[k * m + i] * R[k * n + j];
            }
            double a_ij = aj[i];
            double d = a_ij - qr_ij;
            err_sq += d * d;
            ref_sq += a_ij * a_ij;
        }
    }
    out->fact_residual = ref_sq > 0.0 ? sqrt(err_sq / ref_sq) : sqrt(err_sq);

    /* 3. Normal equations residual ||A^T(Ax - b)||_2 / ||A^T b||_2 */
    double res_sq = 0.0, rhs_sq = 0.0;
    for (size_t k = 0; k < n; k++) {
        const double *ak = A + k * m;
        double g = 0.0, rhs = 0.0;
        for (size_t i = 0; i < m; i++) {
            double ax_i = 0.0;
            for (size_t j = 0; j < n; j++) {
                ax_i += A[j * m + i] * x[j];
            }
            g += ak[i] * (ax_i - b[i]);
            rhs += ak[i] * b[i];
        }
        res_sq += g * g;
        rhs_sq += rhs * rhs;
    }
    out->normal_residual = rhs_sq > 0.0 ? sqrt(res_sq / rhs_sq) : sqrt(res_sq);
}
