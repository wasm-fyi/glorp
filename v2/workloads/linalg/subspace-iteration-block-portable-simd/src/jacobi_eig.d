module jacobi_eig;

import types;

/* Two-pass Modified Gram-Schmidt (DGKS) on column-major n x m block Q */
void orthonormalizeBlock(int n, int m, double* Q) {
    for (int j = 0; j < m; j++) {
        double* qj = Q + cast(size_t)j * n;
        for (int pass = 0; pass < 2; pass++) {
            for (int k = 0; k < j; k++) {
                const double* qk = Q + cast(size_t)k * n;
                double dot = 0.0;
                for (int i = 0; i < n; i++) dot += qk[i] * qj[i];
                for (int i = 0; i < n; i++) qj[i] -= dot * qk[i];
            }
        }
        double nrm2 = 0.0;
        for (int i = 0; i < n; i++) nrm2 += qj[i] * qj[i];
        double nrm = sqrt(nrm2);
        if (nrm > 1e-15) {
            double inv = 1.0 / nrm;
            for (int i = 0; i < n; i++) qj[i] *= inv;
        }
    }
}

/* Cyclic Jacobi symmetric eigensolver on m x m matrix H (overwritten with diagonal),
   accumulating eigenvectors into V (m x m row-major: V[row * m + col]), then sorting descending. */
void jacobiSymmetricEig(int m, double* H, double* V, double* evals) {
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < m; j++) {
            V[cast(size_t)i * m + j] = (i == j) ? 1.0 : 0.0;
        }
    }

    for (int sweep = 0; sweep < 25; sweep++) {
        double off = 0.0;
        for (int p = 0; p < m; p++) {
            for (int q = p + 1; q < m; q++) {
                double hpq = H[cast(size_t)p * m + q];
                off += hpq * hpq;
            }
        }
        if (sqrt(off) < 1e-13) break;

        for (int p = 0; p < m; p++) {
            for (int q = p + 1; q < m; q++) {
                double hpq = H[cast(size_t)p * m + q];
                if (fabs(hpq) < 1e-15) continue;
                double hpp = H[cast(size_t)p * m + p];
                double hqq = H[cast(size_t)q * m + q];
                double tau = (hqq - hpp) / (2.0 * hpq);
                double t = (tau >= 0.0)
                    ? (1.0 / (tau + sqrt(1.0 + tau * tau)))
                    : (-1.0 / (-tau + sqrt(1.0 + tau * tau)));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;

                H[cast(size_t)p * m + p] = hpp - t * hpq;
                H[cast(size_t)q * m + q] = hqq + t * hpq;
                H[cast(size_t)p * m + q] = 0.0;
                H[cast(size_t)q * m + p] = 0.0;

                for (int r = 0; r < m; r++) {
                    if (r == p || r == q) continue;
                    double hrp = H[cast(size_t)r * m + p];
                    double hrq = H[cast(size_t)r * m + q];
                    double nrp = c * hrp - s * hrq;
                    double nrq = s * hrp + c * hrq;
                    H[cast(size_t)r * m + p] = nrp;
                    H[cast(size_t)p * m + r] = nrp;
                    H[cast(size_t)r * m + q] = nrq;
                    H[cast(size_t)q * m + r] = nrq;
                }

                for (int r = 0; r < m; r++) {
                    double vrp = V[cast(size_t)r * m + p];
                    double vrq = V[cast(size_t)r * m + q];
                    V[cast(size_t)r * m + p] = c * vrp - s * vrq;
                    V[cast(size_t)r * m + q] = s * vrp + c * vrq;
                }
            }
        }
    }

    for (int i = 0; i < m; i++) evals[i] = H[cast(size_t)i * m + i];

    /* Sort eigenvalues descending by value (and permute eigenvector columns of V) */
    for (int i = 0; i < m; i++) {
        int best = i;
        for (int j = i + 1; j < m; j++) {
            if (evals[j] > evals[best]) best = j;
        }
        if (best != i) {
            double te = evals[i];
            evals[i] = evals[best];
            evals[best] = te;
            for (int r = 0; r < m; r++) {
                double tv = V[cast(size_t)r * m + i];
                V[cast(size_t)r * m + i] = V[cast(size_t)r * m + best];
                V[cast(size_t)r * m + best] = tv;
            }
        }
    }
}
