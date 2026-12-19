#include "linalg_simd.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace glorp::bl {

Matrix Matrix::create(int r, int c) {
    Matrix m{r, c, nullptr};
    size_t bytes = static_cast<size_t>(r) * static_cast<size_t>(c) * sizeof(double);
    m.data = static_cast<double *>(glorp_calloc(1, bytes > 0 ? bytes : 8));
    return m;
}

Matrix Matrix::identity(int n) {
    Matrix m = create(n, n);
    for (int i = 0; i < n; i++) m.at(i, i) = 1.0;
    return m;
}

void Matrix::zero() {
    if (data && rows > 0 && cols > 0) {
        memset(data, 0, static_cast<size_t>(rows) * static_cast<size_t>(cols) * sizeof(double));
    }
}

Matrix Matrix::transpose() const {
    Matrix t = create(cols, rows);
    for (int i = 0; i < rows; i++) {
        for (int j = 0; j < cols; j++) {
            t.at(j, i) = at(i, j);
        }
    }
    return t;
}

double vec_dot(const double *a, const double *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

void mat_vec_mul(const Matrix &A, const double *x, double *y) {
    for (int i = 0; i < A.rows; i++) {
        y[i] = vec_dot(A.data + i * A.cols, x, A.cols);
    }
}

void mat_mul_transB(const Matrix &A, const Matrix &B, Matrix &C) {
    for (int i = 0; i < A.rows; i++) {
        const double *arow = A.data + i * A.cols;
        for (int j = 0; j < B.rows; j++) {
            C.at(i, j) = vec_dot(arow, B.data + j * B.cols, A.cols);
        }
    }
}

void mat_mul(const Matrix &A, const Matrix &B, Matrix &C) {
    Matrix Bt = B.transpose();
    mat_mul_transB(A, Bt, C);
}

bool cholesky_decompose(const Matrix &A, Matrix &L) {
    const int n = A.rows;
    L.zero();
    for (int i = 0; i < n; i++) {
        for (int j = 0; j <= i; j++) {
            double sum = vec_dot(L.data + i * n, L.data + j * n, j);
            if (i == j) {
                double diag = A.at(i, i) - sum;
                if (diag <= 1e-14) {
                    return false;
                }
                L.at(i, j) = sqrt(diag);
            } else {
                L.at(i, j) = (A.at(i, j) - sum) / L.at(j, j);
            }
        }
    }
    return true;
}

void cholesky_solve_vec(const Matrix &L, const double *b, double *x) {
    const int n = L.rows;
    double *y = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));

    // Forward substitution: L * y = b
    for (int i = 0; i < n; i++) {
        double s = b[i] - vec_dot(L.data + i * n, y, i);
        y[i] = s / L.at(i, i);
    }

    // Backward substitution: L^T * x = y
    for (int i = n - 1; i >= 0; i--) {
        double s = y[i];
        for (int k = i + 1; k < n; k++) {
            s -= L.at(k, i) * x[k];
        }
        x[i] = s / L.at(i, i);
    }
}

bool cholesky_invert_spd(const Matrix &A, Matrix &A_inv) {
    const int n = A.rows;
    Matrix L = Matrix::create(n, n);
    if (!cholesky_decompose(A, L)) {
        return false;
    }
    double *rhs = static_cast<double *>(glorp_calloc(static_cast<size_t>(n), sizeof(double)));
    double *col = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));

    for (int j = 0; j < n; j++) {
        if (j > 0) rhs[j - 1] = 0.0;
        rhs[j] = 1.0;
        cholesky_solve_vec(L, rhs, col);
        for (int i = 0; i < n; i++) {
            A_inv.at(i, j) = col[i];
        }
    }
    return true;
}

} // namespace glorp::bl
