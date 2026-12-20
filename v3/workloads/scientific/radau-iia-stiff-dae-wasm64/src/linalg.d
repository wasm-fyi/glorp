module linalg;

import math_det;

@nogc nothrow:

enum int MAX_N = 8;
enum int MAX_3N = 24;

// Dense partial-pivoting LU decomposition of an m x m matrix A (row-major, stride = ld).
// Stores L (unit diagonal) and U in-place in A, pivot row indices in ipiv[0..m-1].
bool luDecomp(int m, int ld, double* A, int* ipiv) @trusted {
    for (int i = 0; i < m; i++) {
        ipiv[i] = i;
    }
    for (int k = 0; k < m; k++) {
        int piv = k;
        double maxVal = detFabs(A[k * ld + k]);
        for (int i = k + 1; i < m; i++) {
            double v = detFabs(A[i * ld + k]);
            if (v > maxVal) {
                maxVal = v;
                piv = i;
            }
        }
        if (maxVal < 1e-30) {
            return false;
        }
        if (piv != k) {
            for (int j = 0; j < m; j++) {
                double tmp = A[k * ld + j];
                A[k * ld + j] = A[piv * ld + j];
                A[piv * ld + j] = tmp;
            }
            int ti = ipiv[k];
            ipiv[k] = ipiv[piv];
            ipiv[piv] = ti;
        }

        double invDiag = 1.0 / A[k * ld + k];
        for (int i = k + 1; i < m; i++) {
            double factor = A[i * ld + k] * invDiag;
            A[i * ld + k] = factor;
            if (factor == 0.0) continue;
            for (int j = k + 1; j < m; j++) {
                A[i * ld + j] -= factor * A[k * ld + j];
            }
        }
    }
    return true;
}

// Solves P * L * U * x = b in-place (b overwritten with x), using LU from luDecomp.
void luSolve(int m, int ld, const(double)* LU, const(int)* ipiv, double* b) @trusted {
    double[MAX_3N] x;
    for (int i = 0; i < m; i++) {
        x[i] = b[ipiv[i]];
    }
    // Forward substitution L * y = P * b
    for (int i = 0; i < m; i++) {
        double sum = x[i];
        for (int j = 0; j < i; j++) {
            sum -= LU[i * ld + j] * x[j];
        }
        x[i] = sum;
    }
    // Back substitution U * x = y
    for (int i = m - 1; i >= 0; i--) {
        double sum = x[i];
        for (int j = i + 1; j < m; j++) {
            sum -= LU[i * ld + j] * x[j];
        }
        x[i] = sum / LU[i * ld + i];
    }
    for (int i = 0; i < m; i++) {
        b[i] = x[i];
    }
}

double weightedRmsNorm(int n, const(double)* vec, const(double)* scale) @trusted {
    double sum = 0.0;
    for (int i = 0; i < n; i++) {
        double r = vec[i] / scale[i];
        sum += r * r;
    }
    return detSqrt(sum / cast(double)n);
}
