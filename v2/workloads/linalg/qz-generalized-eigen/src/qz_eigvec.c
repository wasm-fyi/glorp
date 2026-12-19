#include "qz_types.h"

/*
 * Stage 3: Deflated Generalized Eigenvector Back-Substitution (LAPACK DTGEVC-style)
 *
 * Solves (beta_k * S - alpha_k * T) * y = 0 for every 1x1 real block and 2x2 complex
 * conjugate block in the generalized real Schur form (S, T), transforms x = Z * y,
 * and computes the maximum normalized generalized eigenpair residual:
 *   || beta_k * A * x_k - alpha_k * B * x_k ||_2 / (|beta_k| * ||A||_F + |alpha_k| * ||B||_F)
 */

/* Solve small m x m real linear system (m <= 4) with partial pivoting and near-singular guard */
static void solve_small_real(int m, double M[4][4], double rhs[4], double sol[4]) {
    double A[4][5];
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < m; j++) A[i][j] = M[i][j];
        A[i][m] = rhs[i];
    }

    for (int k = 0; k < m; k++) {
        int piv = k;
        double maxv = fabs(A[k][k]);
        for (int i = k + 1; i < m; i++) {
            double v = fabs(A[i][k]);
            if (v > maxv) {
                maxv = v;
                piv = i;
            }
        }
        if (piv != k) {
            for (int j = k; j <= m; j++) {
                double t = A[k][j];
                A[k][j] = A[piv][j];
                A[piv][j] = t;
            }
        }
        double diag = A[k][k];
        if (fabs(diag) < 1e-14) {
            diag = (diag >= 0.0) ? 1e-14 : -1e-14;
            A[k][k] = diag;
        }
        for (int i = k + 1; i < m; i++) {
            double f = A[i][k] / diag;
            for (int j = k + 1; j <= m; j++) {
                A[i][j] -= f * A[k][j];
            }
        }
    }

    for (int i = m - 1; i >= 0; i--) {
        double s = A[i][m];
        for (int j = i + 1; j < m; j++) s -= A[i][j] * sol[j];
        sol[i] = s / A[i][i];
    }
}

/* Compute Euclidean norm of complex vector (re, im) of length n */
static double cvec_norm(const double *re, const double *im, int n) {
    double s = 0.0;
    for (int i = 0; i < n; i++) {
        s += re[i] * re[i] + im[i] * im[i];
    }
    return sqrt(s);
}

/* Rescale vector if max component exceeds safe threshold to prevent overflow during back-sub */
static void maybe_rescale_real(double *y, int len) {
    double mx = 0.0;
    for (int i = 0; i < len; i++) {
        double a = fabs(y[i]);
        if (a > mx) mx = a;
    }
    if (mx > 1e6) {
        double inv = 1.0 / mx;
        for (int i = 0; i < len; i++) y[i] *= inv;
    }
}

static void maybe_rescale_complex(double *yr, double *yi, int len) {
    double mx = 0.0;
    for (int i = 0; i < len; i++) {
        double a = fabs(yr[i]) + fabs(yi[i]);
        if (a > mx) mx = a;
    }
    if (mx > 1e6) {
        double inv = 1.0 / mx;
        for (int i = 0; i < len; i++) {
            yr[i] *= inv;
            yi[i] *= inv;
        }
    }
}

double qz_compute_eigenvectors(QzPencil *p, const double *A_orig, const double *B_orig) {
    int n = p->n;
    const double *S = p->A;
    const double *T = p->B;
    const double *Z = p->Z;

    double *yr = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *yi = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *xr = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *xi = (double *)glorp_malloc((size_t)n * sizeof(double));

    double anorm = qz_frobenius_norm(A_orig, n);
    double bnorm = qz_frobenius_norm(B_orig, n);
    double max_rel_res = 0.0;

    int k = 0;
    while (k < n) {
        if (p->block_tag[k] == 0) {
            /* --- 1x1 Real Generalized Eigenpair (alpha_k, beta_k) --- */
            double alpha = p->alpha_r[k];
            double beta = p->beta[k];

            memset(yr, 0, (size_t)n * sizeof(double));
            yr[k] = 1.0;

            int i = k - 1;
            while (i >= 0) {
                if (p->block_tag[i] == -1 && i > 0) {
                    /* 2x2 block at rows (i-1, i) */
                    int r0 = i - 1;
                    int r1 = i;
                    double rhs[4] = {0.0, 0.0, 0.0, 0.0};
                    for (int j = i + 1; j <= k; j++) {
                        rhs[0] -= (beta * QZ_AT(S, n, r0, j) - alpha * QZ_AT(T, n, r0, j)) * yr[j];
                        rhs[1] -= (beta * QZ_AT(S, n, r1, j) - alpha * QZ_AT(T, n, r1, j)) * yr[j];
                    }
                    double M[4][4] = {{0}};
                    M[0][0] = beta * QZ_AT(S, n, r0, r0) - alpha * QZ_AT(T, n, r0, r0);
                    M[0][1] = beta * QZ_AT(S, n, r0, r1) - alpha * QZ_AT(T, n, r0, r1);
                    M[1][0] = beta * QZ_AT(S, n, r1, r0) - alpha * QZ_AT(T, n, r1, r0);
                    M[1][1] = beta * QZ_AT(S, n, r1, r1) - alpha * QZ_AT(T, n, r1, r1);
                    double sol[4] = {0};
                    solve_small_real(2, M, rhs, sol);
                    yr[r0] = sol[0];
                    yr[r1] = sol[1];
                    maybe_rescale_real(yr, k + 1);
                    i -= 2;
                } else {
                    /* 1x1 row at i */
                    double rhs = 0.0;
                    for (int j = i + 1; j <= k; j++) {
                        rhs -= (beta * QZ_AT(S, n, i, j) - alpha * QZ_AT(T, n, i, j)) * yr[j];
                    }
                    double diag = beta * QZ_AT(S, n, i, i) - alpha * QZ_AT(T, n, i, i);
                    if (fabs(diag) < 1e-14) diag = (diag >= 0.0) ? 1e-14 : -1e-14;
                    yr[i] = rhs / diag;
                    maybe_rescale_real(yr, k + 1);
                    i--;
                }
            }

            /* Back-transform x = Z * y and normalize */
            double norm_sq = 0.0;
            for (int r = 0; r < n; r++) {
                double sum = 0.0;
                const double *z_row = Z + (size_t)r * (size_t)n;
                for (int j = 0; j <= k; j++) sum += z_row[j] * yr[j];
                xr[r] = sum;
                norm_sq += sum * sum;
            }
            double inv_norm = (norm_sq > 1e-30) ? (1.0 / sqrt(norm_sq)) : 1.0;
            for (int r = 0; r < n; r++) {
                xr[r] *= inv_norm;
                QZ_AT(p->VR_re, n, r, k) = xr[r];
                QZ_AT(p->VR_im, n, r, k) = 0.0;
            }

            /* Compute normalized pencil residual ||beta * A * x - alpha * B * x||_2 */
            double res_sq = 0.0;
            for (int r = 0; r < n; r++) {
                const double *a_row = A_orig + (size_t)r * (size_t)n;
                const double *b_row = B_orig + (size_t)r * (size_t)n;
                double ax = 0.0, bx = 0.0;
                for (int j = 0; j < n; j++) {
                    ax += a_row[j] * xr[j];
                    bx += b_row[j] * xr[j];
                }
                double diff = beta * ax - alpha * bx;
                res_sq += diff * diff;
            }
            double denom = fabs(beta) * anorm + fabs(alpha) * bnorm;
            double rel = (denom > 1e-15) ? (sqrt(res_sq) / denom) : sqrt(res_sq);
            if (rel > max_rel_res) max_rel_res = rel;

            k++;
        } else {
            /* --- 2x2 Complex Conjugate Generalized Eigenpair at (k, k+1) --- */
            double ar = p->alpha_r[k];
            double ai = p->alpha_i[k];
            double beta = p->beta[k];

            memset(yr, 0, (size_t)n * sizeof(double));
            memset(yi, 0, (size_t)n * sizeof(double));

            /* Local 2x2 complex eigenvector of (beta*S_{kk} - (ar + i*ai)*T_{kk}) * [y_k; y_{k+1}] = 0
             * Note T_{kk} is diagonal (b11, b22).
             * Row 0: (beta*s11 - ar*b11 - i*ai*b11) * y_k + (beta*s12) * y_{k+1} = 0
             * Pick y_k = (beta*s12, 0), y_{k+1} = (-(beta*s11 - ar*b11), +ai*b11) */
            double s11 = QZ_AT(S, n, k, k);
            double s12 = QZ_AT(S, n, k, k + 1);
            double s21 = QZ_AT(S, n, k + 1, k);
            double s22 = QZ_AT(S, n, k + 1, k + 1);
            double b11 = QZ_AT(T, n, k, k);
            double b22 = QZ_AT(T, n, k + 1, k + 1);

            if (fabs(s12) >= fabs(s21)) {
                yr[k]     = beta * s12;
                yi[k]     = 0.0;
                yr[k + 1] = -(beta * s11 - ar * b11);
                yi[k + 1] = ai * b11;
            } else {
                yr[k]     = -(beta * s22 - ar * b22);
                yi[k]     = ai * b22;
                yr[k + 1] = beta * s21;
                yi[k + 1] = 0.0;
            }
            double loc_n = cvec_norm(yr + k, yi + k, 2);
            if (loc_n > 1e-30) {
                yr[k] /= loc_n; yi[k] /= loc_n;
                yr[k + 1] /= loc_n; yi[k + 1] /= loc_n;
            }

            /* Backward substitution upwards from i = k - 1 down to 0 */
            int i = k - 1;
            while (i >= 0) {
                if (p->block_tag[i] == -1 && i > 0) {
                    /* 2x2 real block -> 4x4 real system for [yr[r0], yi[r0], yr[r1], yi[r1]] */
                    int r0 = i - 1;
                    int r1 = i;
                    double rhs[4] = {0.0, 0.0, 0.0, 0.0};
                    for (int j = i + 1; j <= k + 1; j++) {
                        double c0r = beta * QZ_AT(S, n, r0, j) - ar * QZ_AT(T, n, r0, j);
                        double c0i = -ai * QZ_AT(T, n, r0, j);
                        double c1r = beta * QZ_AT(S, n, r1, j) - ar * QZ_AT(T, n, r1, j);
                        double c1i = -ai * QZ_AT(T, n, r1, j);
                        rhs[0] -= (c0r * yr[j] - c0i * yi[j]);
                        rhs[1] -= (c0r * yi[j] + c0i * yr[j]);
                        rhs[2] -= (c1r * yr[j] - c1i * yi[j]);
                        rhs[3] -= (c1r * yi[j] + c1i * yr[j]);
                    }
                    double M[4][4] = {{0}};
                    int rows[2] = {r0, r1};
                    for (int a = 0; a < 2; a++) {
                        for (int b = 0; b < 2; b++) {
                            double mr = beta * QZ_AT(S, n, rows[a], rows[b]) - ar * QZ_AT(T, n, rows[a], rows[b]);
                            double mi = -ai * QZ_AT(T, n, rows[a], rows[b]);
                            M[2 * a][2 * b]         = mr;
                            M[2 * a][2 * b + 1]     = -mi;
                            M[2 * a + 1][2 * b]     = mi;
                            M[2 * a + 1][2 * b + 1] = mr;
                        }
                    }
                    double sol[4] = {0};
                    solve_small_real(4, M, rhs, sol);
                    yr[r0] = sol[0]; yi[r0] = sol[1];
                    yr[r1] = sol[2]; yi[r1] = sol[3];
                    maybe_rescale_complex(yr, yi, k + 2);
                    i -= 2;
                } else {
                    /* 1x1 row -> complex scalar division */
                    double rhs_r = 0.0, rhs_i = 0.0;
                    for (int j = i + 1; j <= k + 1; j++) {
                        double cr = beta * QZ_AT(S, n, i, j) - ar * QZ_AT(T, n, i, j);
                        double ci = -ai * QZ_AT(T, n, i, j);
                        rhs_r -= (cr * yr[j] - ci * yi[j]);
                        rhs_i -= (cr * yi[j] + ci * yr[j]);
                    }
                    double dr = beta * QZ_AT(S, n, i, i) - ar * QZ_AT(T, n, i, i);
                    double di = -ai * QZ_AT(T, n, i, i);
                    double d2 = dr * dr + di * di;
                    if (d2 < 1e-28) d2 = 1e-28;
                    yr[i] = (rhs_r * dr + rhs_i * di) / d2;
                    yi[i] = (rhs_i * dr - rhs_r * di) / d2;
                    maybe_rescale_complex(yr, yi, k + 2);
                    i--;
                }
            }

            /* Transform x = Z * y and normalize */
            for (int r = 0; r < n; r++) {
                double sr = 0.0, si = 0.0;
                const double *z_row = Z + (size_t)r * (size_t)n;
                for (int j = 0; j <= k + 1; j++) {
                    sr += z_row[j] * yr[j];
                    si += z_row[j] * yi[j];
                }
                xr[r] = sr;
                xi[r] = si;
            }
            double cn = cvec_norm(xr, xi, n);
            double inv_cn = (cn > 1e-30) ? (1.0 / cn) : 1.0;
            for (int r = 0; r < n; r++) {
                xr[r] *= inv_cn;
                xi[r] *= inv_cn;
                QZ_AT(p->VR_re, n, r, k)     = xr[r];
                QZ_AT(p->VR_im, n, r, k)     = xi[r];
                QZ_AT(p->VR_re, n, r, k + 1) = xr[r];
                QZ_AT(p->VR_im, n, r, k + 1) = -xi[r];
            }

            /* Verify complex generalized eigenpair residual */
            double res_sq = 0.0;
            for (int r = 0; r < n; r++) {
                const double *a_row = A_orig + (size_t)r * (size_t)n;
                const double *b_row = B_orig + (size_t)r * (size_t)n;
                double axr = 0.0, axi = 0.0, bxr = 0.0, bxi = 0.0;
                for (int j = 0; j < n; j++) {
                    axr += a_row[j] * xr[j];
                    axi += a_row[j] * xi[j];
                    bxr += b_row[j] * xr[j];
                    bxi += b_row[j] * xi[j];
                }
                double dr = beta * axr - (ar * bxr - ai * bxi);
                double di = beta * axi - (ar * bxi + ai * bxr);
                res_sq += dr * dr + di * di;
            }
            double alpha_mag = sqrt(ar * ar + ai * ai);
            double denom = fabs(beta) * anorm + alpha_mag * bnorm;
            double rel = (denom > 1e-15) ? (sqrt(res_sq) / denom) : sqrt(res_sq);
            if (rel > max_rel_res) max_rel_res = rel;

            k += 2;
        }
    }

    return max_rel_res;
}
