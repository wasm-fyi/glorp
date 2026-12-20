#include "hessenberg.hpp"

namespace schur {

void reduce_to_hessenberg(DenseMatrix& H, DenseMatrix& Q, int ilo, int ihi) {
    int n = H.n;
    Q = DenseMatrix::identity(n);
    if (ihi - ilo < 2) return;

    double* tau = static_cast<double*>(glorp_calloc(static_cast<size_t>(n), sizeof(double)));
    double* v   = static_cast<double*>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));

    /* Phase 1: DGEHRD — Householder reduction to upper Hessenberg form */
    for (int k = ilo; k <= ihi - 2; ++k) {
        int m = ihi - k; /* length of column slice H(k+1..ihi, k) */
        double scale = 0.0;
        for (int i = k + 1; i <= ihi; ++i) {
            double a = dabs(H(i, k));
            if (a > scale) scale = a;
        }
        if (scale == 0.0) {
            tau[k] = 0.0;
            continue;
        }

        double ssq = 0.0;
        for (int i = k + 1; i <= ihi; ++i) {
            double vi = H(i, k) / scale;
            v[i - (k + 1)] = vi;
            ssq += vi * vi;
        }
        double alpha = v[0];
        double beta = -dsign(sqrt(ssq), alpha);
        double v0 = alpha - beta;
        double inv_v0 = 1.0 / v0;
        v[0] = 1.0;
        double vnorm2 = 1.0;
        for (int i = 1; i < m; ++i) {
            v[i] *= inv_v0;
            vnorm2 += v[i] * v[i];
        }
        double t = 2.0 / vnorm2;
        tau[k] = t;

        /* Set H(k+1, k) to beta*scale and store normalized Householder vector in H(k+2..ihi, k) */
        H(k + 1, k) = beta * scale;
        for (int i = 1; i < m; ++i) {
            H(k + 1 + i, k) = v[i];
        }

        /* Apply reflector from the left: H(k+1..ihi, k+1..n-1) -= t * v * (v^T * H) */
        for (int j = k + 1; j < n; ++j) {
            double dot = 0.0;
            for (int i = 0; i < m; ++i) {
                dot += v[i] * H(k + 1 + i, j);
            }
            double f = t * dot;
            for (int i = 0; i < m; ++i) {
                H(k + 1 + i, j) -= f * v[i];
            }
        }

        /* Apply reflector from the right: H(0..ihi, k+1..ihi) -= t * (H * v) * v^T */
        for (int i = 0; i <= ihi; ++i) {
            double dot = 0.0;
            for (int j = 0; j < m; ++j) {
                dot += H(i, k + 1 + j) * v[j];
            }
            double f = t * dot;
            for (int j = 0; j < m; ++j) {
                H(i, k + 1 + j) -= f * v[j];
            }
        }
    }

    /* Phase 2: DORGHR — Backward accumulation of orthogonal matrix Q */
    for (int k = ihi - 2; k >= ilo; --k) {
        double t = tau[k];
        int m = ihi - k;
        if (t != 0.0) {
            v[0] = 1.0;
            for (int i = 1; i < m; ++i) {
                v[i] = H(k + 1 + i, k);
            }
            /* Q(k+1..ihi, k+1..ihi) = (I - t * v * v^T) * Q(k+1..ihi, k+1..ihi) */
            for (int j = k + 1; j <= ihi; ++j) {
                double dot = 0.0;
                for (int i = 0; i < m; ++i) {
                    dot += v[i] * Q(k + 1 + i, j);
                }
                double f = t * dot;
                for (int i = 0; i < m; ++i) {
                    Q(k + 1 + i, j) -= f * v[i];
                }
            }
        }
        /* Zero strictly sub-Hessenberg entries of column k */
        for (int i = k + 2; i <= ihi; ++i) {
            H(i, k) = 0.0;
        }
    }

    glorp_free(v);
    glorp_free(tau);
}

} /* namespace schur */
