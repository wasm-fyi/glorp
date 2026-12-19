#include "qz_types.h"

/*
 * Stage 1: Hessenberg-Triangular Reduction (Moler-Stewart Phase 1 / LAPACK DGGHRD)
 *
 * Reduces matrix pencil (A, B) via orthogonal equivalences Q^T * A * Z and Q^T * B * Z
 * so that A is upper Hessenberg and B is upper triangular.
 */
void qz_hessenberg_triangular(QzPencil *p) {
    int n = p->n;
    double *A = p->A;
    double *B = p->B;
    double *Q = p->Q;
    double *Z = p->Z;

    qz_mat_eye(Q, n);
    qz_mat_eye(Z, n);

    double *v = (double *)glorp_malloc((size_t)n * sizeof(double));

    /* Step 1a: Householder QR factorization of B -> B becomes upper triangular R.
     * Apply Q_k^T from the left to both B and A, and accumulate Q = Q * Q_k. */
    for (int k = 0; k < n - 1; k++) {
        double norm_sq = 0.0;
        for (int i = k; i < n; i++) {
            double val = QZ_AT(B, n, i, k);
            v[i] = val;
            norm_sq += val * val;
        }
        double norm = sqrt(norm_sq);
        if (norm < 1e-15) continue;

        double x0 = v[k];
        double alpha = (x0 >= 0.0) ? -norm : norm;
        double v0 = x0 - alpha;
        if (fabs(v0) < 1e-300) continue;

        v[k] = 1.0;
        double v_norm_sq = 1.0;
        for (int i = k + 1; i < n; i++) {
            v[i] /= v0;
            v_norm_sq += v[i] * v[i];
        }
        double tau = 2.0 / v_norm_sq;

        /* Apply reflector from left to B[k..n-1, k..n-1] */
        QZ_AT(B, n, k, k) = alpha;
        for (int i = k + 1; i < n; i++) QZ_AT(B, n, i, k) = 0.0;
        for (int j = k + 1; j < n; j++) {
            double dot = 0.0;
            for (int i = k; i < n; i++) dot += v[i] * QZ_AT(B, n, i, j);
            double s = tau * dot;
            for (int i = k; i < n; i++) QZ_AT(B, n, i, j) -= s * v[i];
        }

        /* Apply reflector from left to A[k..n-1, 0..n-1] */
        for (int j = 0; j < n; j++) {
            double dot = 0.0;
            for (int i = k; i < n; i++) dot += v[i] * QZ_AT(A, n, i, j);
            double s = tau * dot;
            for (int i = k; i < n; i++) QZ_AT(A, n, i, j) -= s * v[i];
        }

        /* Accumulate Q = Q * H_k (right multiply on columns k..n-1) */
        for (int i = 0; i < n; i++) {
            double *q_row = Q + (size_t)i * (size_t)n;
            double dot = 0.0;
            for (int j = k; j < n; j++) dot += q_row[j] * v[j];
            double s = tau * dot;
            for (int j = k; j < n; j++) q_row[j] -= s * v[j];
        }
    }

    /* Step 1b: Alternating Givens reduction of A to upper Hessenberg while keeping B upper triangular.
     * For each column j = 0..n-3, zero A[i, j] from bottom (i = n-1) up to j+2:
     *   1. Left Givens on rows (i-1, i) annihilates A[i, j], introducing bulge B[i, i-1].
     *   2. Right Givens on cols (i-1, i) annihilates B[i, i-1], restoring B upper triangular. */
    for (int j = 0; j < n - 2; j++) {
        for (int i = n - 1; i >= j + 2; i--) {
            double a1 = QZ_AT(A, n, i - 1, j);
            double a2 = QZ_AT(A, n, i, j);
            if (fabs(a2) > 1e-300) {
                QzGivens g = qz_givens(a1, a2);
                qz_apply_givens_left(A, n, i - 1, i, j, n, g.c, g.s);
                QZ_AT(A, n, i, j) = 0.0;
                qz_apply_givens_left(B, n, i - 1, i, i - 1, n, g.c, g.s);
                /* Q <- Q * G^T : since left apply used [c s; -s c] = G, Q_new = Q * G^T => right apply with (c, s) */
                qz_apply_givens_right(Q, n, i - 1, i, 0, n, g.c, g.s);
            }

            /* Restore B[i, i-1] = 0 via right Givens on columns (i-1, i):
             * We want [b_i,i-1  b_i,i] * [c -s; s c] = [0  r] => rotate (b_i,i, b_i,i-1) */
            double b_sub = QZ_AT(B, n, i, i - 1);
            double b_diag = QZ_AT(B, n, i, i);
            if (fabs(b_sub) > 1e-300) {
                /* Want c * b_sub + s * b_diag = 0 => pick Givens on (b_diag, -b_sub) */
                QzGivens gr = qz_givens(b_diag, -b_sub);
                /* Apply [c s; -s c]^T = [c -s; s c] on cols (i-1, i):
                 * col(i-1)' =  c * col(i-1) + s * col(i)
                 * col(i)'   = -s * col(i-1) + c * col(i)
                 * Wait: check row i:
                 * new B[i, i-1] = c * b_sub + s * b_diag.
                 * With qz_givens(b_diag, -b_sub): c*b_diag + s*(-b_sub) = r, -s*b_diag + c*(-b_sub) = 0 => c*b_sub + s*b_diag = 0! */
                qz_apply_givens_right(B, n, i - 1, i, 0, i + 1, gr.c, gr.s);
                QZ_AT(B, n, i, i - 1) = 0.0;
                qz_apply_givens_right(A, n, i - 1, i, 0, n, gr.c, gr.s);
                qz_apply_givens_right(Z, n, i - 1, i, 0, n, gr.c, gr.s);
            }
        }
    }
}
