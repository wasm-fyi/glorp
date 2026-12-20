module cholesky;

import core.simd;
import ldc.simd : loadUnaligned;
import ldc.intrinsics : llvm_sqrt, llvm_fabs;

@nogc nothrow:

enum size_t MAT_N = 64;
enum size_t PACKED_LEN = MAT_N * (MAT_N + 1) / 2;
enum size_t NUM_RHS = 12;

pragma(inline, true)
size_t packedIdx(size_t row, size_t col) {
    return (row * (row + 1)) / 2 + col;
}

double expPure(double x) {
    if (x < -40.0) return 0.0;
    if (x > 40.0) x = 40.0;
    enum double INV_LN2 = 1.44269504088896340736;
    enum double LN2 = 0.69314718055994530942;
    int k = cast(int)(x * INV_LN2);
    if (x < 0.0) k -= 1;
    double r = x - cast(double)k * LN2;
    double er = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r * (1.0 / 720.0 + r / 5040.0))))));
    double scale = 1.0;
    while (k > 0) { scale *= 2.0; --k; }
    while (k < 0) { scale *= 0.5; ++k; }
    return er * scale;
}

double lnPure(double x) {
    if (x <= 1e-30) return -69.0;
    int exp2 = 0;
    while (x >= 2.0) { x *= 0.5; ++exp2; }
    while (x < 1.0)  { x *= 2.0; --exp2; }
    double y = (x - 1.0) / (x + 1.0);
    double y2 = y * y;
    double lnx = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 * (1.0 / 9.0 + y2 / 11.0)))));
    enum double LN2 = 0.69314718055994530942;
    return lnx + cast(double)exp2 * LN2;
}

pragma(inline, true)
double dotSimd(const(double)* a, const(double)* b, size_t n) {
    double2 acc = 0.0;
    size_t i = 0;
    for (; i + 2 <= n; i += 2) {
        double2 va = loadUnaligned!double2(a + i);
        double2 vb = loadUnaligned!double2(b + i);
        acc += va * vb;
    }
    double sum = acc[0] + acc[1];
    if (i < n) {
        sum += a[i] * b[i];
    }
    return sum;
}

/// In-place Cholesky L*L^T factorization of a packed lower-triangular SPD matrix.
bool choleskyFactorPacked(double* L, size_t n) {
    for (size_t i = 0; i < n; ++i) {
        const size_t row_i_off = (i * (i + 1)) / 2;
        double* row_i = L + row_i_off;

        for (size_t j = 0; j < i; ++j) {
            const double* row_j = L + (j * (j + 1)) / 2;
            double s = row_i[j] - dotSimd(row_i, row_j, j);
            row_i[j] = s / row_j[j];
        }

        double diag = row_i[i] - dotSimd(row_i, row_i, i);
        if (!(diag > 1e-15)) {
            return false;
        }
        row_i[i] = llvm_sqrt(diag);
    }
    return true;
}

/// Solves L * L^T * x = b using packed lower-triangular Cholesky factor L.
void choleskySolvePacked(const(double)* L, size_t n, const(double)* b, double* x) {
    // Forward substitution: L * y = b (stored in x)
    for (size_t i = 0; i < n; ++i) {
        const(double)* row_i = L + (i * (i + 1)) / 2;
        double s = b[i] - dotSimd(row_i, x, i);
        x[i] = s / row_i[i];
    }

    // Backward substitution: L^T * x = y
    for (size_t ii = n; ii > 0; --ii) {
        size_t i = ii - 1;
        double s = x[i];
        for (size_t k = i + 1; k < n; ++k) {
            s -= L[packedIdx(k, i)] * x[k];
        }
        x[i] = s / L[packedIdx(i, i)];
    }
}

/// Computes max |A*x - b| / max |b| against original packed symmetric matrix A.
double verifyResidualPacked(const(double)* A, size_t n, const(double)* x, const(double)* b) {
    double max_err = 0.0;
    double max_b = 1e-15;
    for (size_t i = 0; i < n; ++i) {
        double ab = llvm_fabs(b[i]);
        if (ab > max_b) max_b = ab;

        // Row i of symmetric A: A[i, 0..i] + A[i+1..n-1, i]
        const(double)* row_i = A + (i * (i + 1)) / 2;
        double ax = dotSimd(row_i, x, i + 1);
        for (size_t k = i + 1; k < n; ++k) {
            ax += A[packedIdx(k, i)] * x[k];
        }
        double err = llvm_fabs(ax - b[i]);
        if (err > max_err) max_err = err;
    }
    return max_err / max_b;
}

double computeLogDet(const(double)* L, size_t n) {
    double s = 0.0;
    for (size_t i = 0; i < n; ++i) {
        s += lnPure(L[packedIdx(i, i)]);
    }
    return 2.0 * s;
}
