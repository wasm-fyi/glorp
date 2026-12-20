#include "svd.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline double abs_d(double v) { return v < 0.0 ? -v : v; }

/// One-sided Jacobi SVD on B (m x k, m >= k).
/// Overwrites B columns with orthogonal scaled singular vectors, outputs singular values sigma[0..k-1].
static void jacobi_one_sided(double *b, size_t m, size_t k, double *sigma) {
    const size_t max_sweeps = 20;
    const double eps = 1e-13;

    for (size_t sweep = 0; sweep < max_sweeps; sweep++) {
        int converged = 1;
        for (size_t p = 0; p + 1 < k; p++) {
            for (size_t q = p + 1; q < k; q++) {
                double app = 0.0, aqq = 0.0, apq = 0.0;
                for (size_t i = 0; i < m; i++) {
                    double bp = b[i * k + p];
                    double bq = b[i * k + q];
                    app += bp * bp;
                    aqq += bq * bq;
                    apq += bp * bq;
                }
                double thresh = eps * sqrt(app * aqq);
                if (abs_d(apq) <= thresh || (app == 0.0 && aqq == 0.0)) continue;
                converged = 0;

                double zeta = (aqq - app) / (2.0 * apq);
                double t = (zeta >= 0.0)
                    ? 1.0 / (zeta + sqrt(1.0 + zeta * zeta))
                    : -1.0 / (-zeta + sqrt(1.0 + zeta * zeta));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = c * t;

                for (size_t i = 0; i < m; i++) {
                    double bp = b[i * k + p];
                    double bq = b[i * k + q];
                    b[i * k + p] = c * bp - s * bq;
                    b[i * k + q] = s * bp + c * bq;
                }
            }
        }
        if (converged) break;
    }

    for (size_t j = 0; j < k; j++) {
        double n2 = 0.0;
        for (size_t i = 0; i < m; i++) {
            double v = b[i * k + j];
            n2 += v * v;
        }
        double sig = sqrt(n2);
        sigma[j] = sig;
        if (sig > 1e-15) {
            double inv = 1.0 / sig;
            for (size_t i = 0; i < m; i++) b[i * k + j] *= inv;
        } else {
            for (size_t i = 0; i < m; i++) b[i * k + j] = (i == j) ? 1.0 : 0.0;
        }
    }

    // Sort singular values and corresponding left singular vector columns descending
    for (size_t p = 0; p + 1 < k; p++) {
        size_t best = p;
        for (size_t q = p + 1; q < k; q++) {
            if (sigma[q] > sigma[best]) best = q;
        }
        if (best != p) {
            double ts = sigma[p];
            sigma[p] = sigma[best];
            sigma[best] = ts;
            for (size_t i = 0; i < m; i++) {
                double tu = b[i * k + p];
                b[i * k + p] = b[i * k + best];
                b[i * k + best] = tu;
            }
        }
    }
}

void compute_left_svd(const double *a, size_t m, size_t n, double *u_out, double *sigma_out) {
    if (m >= n) {
        memcpy(u_out, a, m * n * sizeof(double));
        jacobi_one_sided(u_out, m, n, sigma_out);
        return;
    }

    // m < n: Householder LQ on A (m x n) -> L (m x m) such that A = L * Q,
    // so left singular vectors & singular values of A equal those of L!
    double *work = (double *)glorp_malloc(m * n * sizeof(double));
    double *v = (double *)glorp_malloc(n * sizeof(double));
    memcpy(work, a, m * n * sizeof(double));

    for (size_t k = 0; k < m; k++) {
        size_t len = n - k;
        double norm2 = 0.0;
        for (size_t j = 0; j < len; j++) {
            double val = work[k * n + (k + j)];
            v[j] = val;
            norm2 += val * val;
        }
        if (norm2 == 0.0) continue;
        double norm = sqrt(norm2);
        double x0 = v[0];
        double beta = (x0 <= 0.0) ? norm : -norm;
        double v0 = x0 - beta;
        if (abs_d(v0) < 1e-30) continue;
        double inv_v0 = 1.0 / v0;
        v[0] = 1.0;
        for (size_t j = 1; j < len; j++) v[j] *= inv_v0;
        double tau = (beta - x0) / beta;

        work[k * n + k] = beta;
        for (size_t j = k + 1; j < n; j++) work[k * n + j] = 0.0;

        // Apply (I - tau * v * v^T) from the right to remaining rows k+1 .. m-1
        for (size_t r = k + 1; r < m; r++) {
            double dot = 0.0;
            for (size_t j = 0; j < len; j++) {
                dot += work[r * n + (k + j)] * v[j];
            }
            double sc = tau * dot;
            for (size_t j = 0; j < len; j++) {
                work[r * n + (k + j)] -= sc * v[j];
            }
        }
    }

    // Extract lower-triangular m x m matrix L into u_out
    for (size_t i = 0; i < m; i++) {
        for (size_t j = 0; j < m; j++) {
            u_out[i * m + j] = (j <= i) ? work[i * n + j] : 0.0;
        }
    }
    glorp_free(v);
    glorp_free(work);

    jacobi_one_sided(u_out, m, m, sigma_out);
}

void mat_transpose(const double *a, size_t rows, size_t cols, double *out) {
    for (size_t i = 0; i < rows; i++) {
        for (size_t j = 0; j < cols; j++) {
            out[j * rows + i] = a[i * cols + j];
        }
    }
}

double check_orthonormal(const double *u, size_t m, size_t r) {
    double max_err = 0.0;
    for (size_t i = 0; i < r; i++) {
        for (size_t j = 0; j < r; j++) {
            double dot = 0.0;
            for (size_t k = 0; k < m; k++) {
                dot += u[k * r + i] * u[k * r + j];
            }
            double err = abs_d(dot - (i == j ? 1.0 : 0.0));
            if (err > max_err) max_err = err;
        }
    }
    return max_err;
}
