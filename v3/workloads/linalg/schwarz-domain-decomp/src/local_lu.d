module local_lu;

import types;

void csrmv(const ref CsrMatrix A, const double* x, double* y) {
    for (int i = 0; i < A.n; i++) {
        double acc = 0.0;
        for (int p = A.row_ptr[i]; p < A.row_ptr[i + 1]; p++) {
            acc += A.vals[p] * x[A.col_idx[p]];
        }
        y[i] = acc;
    }
}

double vecNorm2(int n, const double* v) {
    double s = 0.0;
    for (int i = 0; i < n; i++) s += v[i] * v[i];
    return sqrt(s);
}

/* Dense LU factorization with partial pivoting: A is n x n row-major, overwritten in place */
int denseLuFactor(int n, double* A, int* piv) {
    for (int i = 0; i < n; i++) piv[i] = i;
    for (int k = 0; k < n; k++) {
        int p = k;
        double maxv = fabs(A[cast(size_t)k * n + k]);
        for (int i = k + 1; i < n; i++) {
            double v = fabs(A[cast(size_t)i * n + k]);
            if (v > maxv) {
                maxv = v;
                p = i;
            }
        }
        if (maxv < 1e-15) return -1;
        if (p != k) {
            int tp = piv[k]; piv[k] = piv[p]; piv[p] = tp;
            double* rk = A + cast(size_t)k * n;
            double* rp = A + cast(size_t)p * n;
            for (int j = 0; j < n; j++) {
                double t = rk[j]; rk[j] = rp[j]; rp[j] = t;
            }
        }
        double inv = 1.0 / A[cast(size_t)k * n + k];
        const double* rk = A + cast(size_t)k * n;
        for (int i = k + 1; i < n; i++) {
            double* ri = A + cast(size_t)i * n;
            double f = ri[k] * inv;
            ri[k] = f;
            for (int j = k + 1; j < n; j++) {
                ri[j] -= f * rk[j];
            }
        }
    }
    return 0;
}

void denseLuSolve(int n, const double* LU, const int* piv, const double* b, double* x) {
    for (int i = 0; i < n; i++) x[i] = b[piv[i]];
    for (int i = 0; i < n; i++) {
        double s = x[i];
        const double* ri = LU + cast(size_t)i * n;
        for (int j = 0; j < i; j++) s -= ri[j] * x[j];
        x[i] = s;
    }
    for (int i = n - 1; i >= 0; i--) {
        double s = x[i];
        const double* ri = LU + cast(size_t)i * n;
        for (int j = i + 1; j < n; j++) s -= ri[j] * x[j];
        x[i] = s / ri[i];
    }
}
