#include "svd_jacobi.h"
#include "glorp_shim.h"
#include <math.h>
#include <stdlib.h>

static double safe_hypot(double a, double b) {
    double aa = fabs(a);
    double ab = fabs(b);
    if (aa < ab) {
        double t = aa;
        aa = ab;
        ab = t;
    }
    if (aa == 0.0) return 0.0;
    double r = ab / aa;
    return aa * sqrt(1.0 + r * r);
}

/* One-sided Jacobi SVD on tall-or-square M x N (M >= N) matrix B = U_b * S * V_b^T. */
static int jacobi_svd_tall(const double *B, size_t m, size_t n, double *U, double *S, double *V) {
    double *W = (double *)glorp_malloc(m * n * sizeof(double));
    double *Q = (double *)glorp_malloc(n * n * sizeof(double));
    size_t *order = (size_t *)glorp_malloc(n * sizeof(size_t));
    if (!W || !Q || !order) return -1;

    /* Copy B into W and initialize Q = I_n */
    for (size_t i = 0; i < m * n; i++) W[i] = B[i];
    for (size_t i = 0; i < n * n; i++) Q[i] = 0.0;
    for (size_t i = 0; i < n; i++) Q[i * n + i] = 1.0;

    double frob2 = 0.0;
    for (size_t i = 0; i < m * n; i++) frob2 += W[i] * W[i];
    double col_floor = 1.0e-30 * (frob2 > 1.0 ? frob2 : 1.0);

    int sweeps = 0;
    const int max_sweeps = 64;
    for (int sweep = 0; sweep < max_sweeps; sweep++) {
        sweeps = sweep + 1;
        int rotated = 0;
        for (size_t p = 0; p < n; p++) {
            for (size_t q = p + 1; q < n; q++) {
                double app = 0.0, aqq = 0.0, apq = 0.0;
                for (size_t i = 0; i < m; i++) {
                    double wp = W[i * n + p];
                    double wq = W[i * n + q];
                    app += wp * wp;
                    aqq += wq * wq;
                    apq += wp * wq;
                }
                if (app <= col_floor || aqq <= col_floor) continue;
                if (apq * apq <= 1.0e-28 * app * aqq) {
                    continue;
                }
                rotated = 1;
                double tau = (aqq - app) / (2.0 * apq);
                double t = (tau >= 0.0)
                    ? 1.0 / (tau + sqrt(1.0 + tau * tau))
                    : -1.0 / (-tau + sqrt(1.0 + tau * tau));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;

                for (size_t i = 0; i < m; i++) {
                    double wp = W[i * n + p];
                    double wq = W[i * n + q];
                    W[i * n + p] = c * wp - s * wq;
                    W[i * n + q] = s * wp + c * wq;
                }
                for (size_t i = 0; i < n; i++) {
                    double vp = Q[i * n + p];
                    double vq = Q[i * n + q];
                    Q[i * n + p] = c * vp - s * vq;
                    Q[i * n + q] = s * vp + c * vq;
                }
            }
        }
        if (!rotated) break;
    }

    /* Extract column norms as singular values and normalize U columns */
    double *norms = (double *)glorp_malloc(n * sizeof(double));
    if (!norms) return -1;
    for (size_t j = 0; j < n; j++) {
        double ss = 0.0;
        for (size_t i = 0; i < m; i++) {
            double v = W[i * n + j];
            ss += v * v;
        }
        norms[j] = sqrt(ss);
        order[j] = j;
    }

    /* Sort singular values descending */
    for (size_t i = 0; i < n; i++) {
        size_t best = i;
        for (size_t j = i + 1; j < n; j++) {
            if (norms[order[j]] > norms[order[best]]) best = j;
        }
        if (best != i) {
            size_t tmp = order[i];
            order[i] = order[best];
            order[best] = tmp;
        }
    }

    for (size_t j = 0; j < n; j++) {
        size_t col = order[j];
        double sig = norms[col];
        S[j] = sig;
        if (sig > 1.0e-15) {
            double inv = 1.0 / sig;
            for (size_t i = 0; i < m; i++) {
                U[i * n + j] = W[i * n + col] * inv;
            }
        } else {
            for (size_t i = 0; i < m; i++) U[i * n + j] = 0.0;
        }
        for (size_t i = 0; i < n; i++) {
            V[i * n + j] = Q[i * n + col];
        }
    }
    return sweeps;
}

int compute_thin_svd(const double *A, size_t m, size_t n, ThinSvd *out) {
    size_t r = m < n ? m : n;
    out->m = m;
    out->n = n;
    out->r = r;
    out->U = (double *)glorp_malloc(m * r * sizeof(double));
    out->S = (double *)glorp_malloc(r * sizeof(double));
    out->V = (double *)glorp_malloc(n * r * sizeof(double));
    if (!out->U || !out->S || !out->V) return -1;

    if (m >= n) {
        out->sweeps = jacobi_svd_tall(A, m, n, out->U, out->S, out->V);
    } else {
        /* Transpose A (m x n) -> AT (n x m) where n > m, then swap U and V */
        double *AT = (double *)glorp_malloc(n * m * sizeof(double));
        if (!AT) return -1;
        for (size_t i = 0; i < m; i++) {
            for (size_t j = 0; j < n; j++) {
                AT[j * m + i] = A[i * n + j];
            }
        }
        out->sweeps = jacobi_svd_tall(AT, n, m, out->V, out->S, out->U);
    }
    (void)safe_hypot;
    return out->sweeps >= 0 ? 0 : -1;
}
