#include "pseudoinv.h"
#include "glorp_shim.h"
#include <math.h>

static void matmul_nn(const double *A, size_t rows, size_t inner, const double *B, size_t cols, double *C) {
    for (size_t i = 0; i < rows; i++) {
        for (size_t j = 0; j < cols; j++) {
            double s = 0.0;
            for (size_t k = 0; k < inner; k++) {
                s += A[i * inner + k] * B[k * cols + j];
            }
            C[i * cols + j] = s;
        }
    }
}

static double frob_norm(const double *A, size_t len) {
    double s = 0.0;
    for (size_t i = 0; i < len; i++) s += A[i] * A[i];
    return sqrt(s);
}

static double sym_defect_frob(const double *M, size_t d) {
    double s = 0.0;
    for (size_t i = 0; i < d; i++) {
        for (size_t j = i + 1; j < d; j++) {
            double diff = M[i * d + j] - M[j * d + i];
            s += 2.0 * diff * diff;
        }
    }
    return sqrt(s);
}

int compute_pinv_and_solve(
    const double *J,
    size_t m,
    size_t n,
    const double *b,
    double trunc_tol,
    double lambda,
    double *x_tikh,
    double *pinv_tikh,
    PinvMetrics *metrics,
    const ThinSvd *svd
) {
    size_t r = svd->r;
    double *pinv_trunc = (double *)glorp_malloc(n * m * sizeof(double));
    double *JJp = (double *)glorp_malloc(m * m * sizeof(double));
    double *JpJ = (double *)glorp_malloc(n * n * sizeof(double));
    double *JJpJ = (double *)glorp_malloc(m * n * sizeof(double));
    double *JpJJp = (double *)glorp_malloc(n * m * sizeof(double));
    double *ut_b = (double *)glorp_malloc(r * sizeof(double));
    double *Jx = (double *)glorp_malloc(m * sizeof(double));
    double *Jt_res = (double *)glorp_malloc(n * sizeof(double));
    double *Jt_b = (double *)glorp_malloc(n * sizeof(double));
    if (!pinv_trunc || !JJp || !JpJ || !JJpJ || !JpJJp || !ut_b || !Jx || !Jt_res || !Jt_b) {
        return -1;
    }

    size_t eff_rank = 0;
    double s_max = r > 0 ? svd->S[0] : 0.0;
    double abs_tol = trunc_tol * s_max;

    /* Form both truncated Moore-Penrose J+ and Tikhonov-damped J+_lambda */
    for (size_t i = 0; i < n * m; i++) {
        pinv_trunc[i] = 0.0;
        pinv_tikh[i] = 0.0;
    }

    for (size_t k = 0; k < r; k++) {
        double sig = svd->S[k];
        double inv_trunc = (sig > abs_tol) ? (1.0 / sig) : 0.0;
        if (sig > abs_tol) eff_rank++;
        double inv_tikh = sig / (sig * sig + lambda * lambda);

        for (size_t i = 0; i < n; i++) {
            double v_ik = svd->V[i * r + k];
            double vt_k = v_ik * inv_trunc;
            double vd_k = v_ik * inv_tikh;
            for (size_t j = 0; j < m; j++) {
                double u_jk = svd->U[j * r + k];
                pinv_trunc[i * m + j] += vt_k * u_jk;
                pinv_tikh[i * m + j] += vd_k * u_jk;
            }
        }
    }

    /* Check all 4 Moore-Penrose axioms on pinv_trunc */
    matmul_nn(J, m, n, pinv_trunc, m, JJp);
    matmul_nn(pinv_trunc, n, m, J, n, JpJ);
    matmul_nn(JJp, m, m, J, n, JJpJ);
    matmul_nn(pinv_trunc, n, m, JJp, m, JpJJp);

    double j_norm = frob_norm(J, m * n);
    double jp_norm = frob_norm(pinv_trunc, n * m);

    double err1 = 0.0;
    for (size_t i = 0; i < m * n; i++) {
        double d = JJpJ[i] - J[i];
        err1 += d * d;
    }
    double err2 = 0.0;
    for (size_t i = 0; i < n * m; i++) {
        double d = JpJJp[i] - pinv_trunc[i];
        err2 += d * d;
    }

    metrics->mp_id1 = j_norm > 0.0 ? sqrt(err1) / j_norm : sqrt(err1);
    metrics->mp_id2 = jp_norm > 0.0 ? sqrt(err2) / jp_norm : sqrt(err2);
    metrics->mp_id3 = sym_defect_frob(JJp, m);
    metrics->mp_id4 = sym_defect_frob(JpJ, n);
    metrics->eff_rank = eff_rank;

    /* Solve damped least squares x_tikh = J+_lambda * b */
    for (size_t k = 0; k < r; k++) {
        double s = 0.0;
        for (size_t j = 0; j < m; j++) s += svd->U[j * r + k] * b[j];
        ut_b[k] = s;
    }
    for (size_t i = 0; i < n; i++) {
        double s = 0.0;
        for (size_t k = 0; k < r; k++) {
            double sig = svd->S[k];
            double filt = sig / (sig * sig + lambda * lambda);
            s += svd->V[i * r + k] * filt * ut_b[k];
        }
        x_tikh[i] = s;
    }

    /* Verify normal equations residual: (J^T J + lambda^2 I) x - J^T b = J^T (J x - b) + lambda^2 x */
    for (size_t i = 0; i < m; i++) {
        double s = 0.0;
        for (size_t j = 0; j < n; j++) s += J[i * n + j] * x_tikh[j];
        Jx[i] = s - b[i];
    }
    double misfit2 = 0.0;
    for (size_t i = 0; i < m; i++) misfit2 += Jx[i] * Jx[i];

    double norm_res2 = 0.0, jtb2 = 0.0, x2 = 0.0;
    for (size_t j = 0; j < n; j++) {
        double g = 0.0, rhs = 0.0;
        for (size_t i = 0; i < m; i++) {
            g += J[i * n + j] * Jx[i];
            rhs += J[i * n + j] * b[i];
        }
        double res_j = g + lambda * lambda * x_tikh[j];
        Jt_res[j] = res_j;
        Jt_b[j] = rhs;
        norm_res2 += res_j * res_j;
        jtb2 += rhs * rhs;
        x2 += x_tikh[j] * x_tikh[j];
    }

    metrics->data_misfit = sqrt(misfit2);
    metrics->sol_norm = sqrt(x2);
    metrics->tikhonov_normal_res = jtb2 > 0.0 ? sqrt(norm_res2 / jtb2) : sqrt(norm_res2);
    return 0;
}
