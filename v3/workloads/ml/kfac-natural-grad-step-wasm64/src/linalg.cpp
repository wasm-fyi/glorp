#include "linalg.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

namespace kfac {

Matrix::Matrix(size_t r, size_t c) {
    resize(r, c);
}

void Matrix::resize(size_t r, size_t c) {
    rows = r;
    cols = c;
    size_t n = r * c;
    if (n > 0) {
        data = static_cast<double*>(glorp_calloc(n, sizeof(double)));
    } else {
        data = nullptr;
    }
}

void Matrix::zero() {
    if (data && rows * cols > 0) {
        memset(data, 0, rows * cols * sizeof(double));
    }
}

void Matrix::set_identity() {
    zero();
    size_t n = rows < cols ? rows : cols;
    for (size_t i = 0; i < n; i++) {
        (*this)(i, i) = 1.0;
    }
}

void gemm_nn(const Matrix& A, const Matrix& B, Matrix& C, double alpha, double beta) {
    const size_t M = A.rows;
    const size_t K = A.cols;
    const size_t N = B.cols;
    for (size_t i = 0; i < M; i++) {
        for (size_t j = 0; j < N; j++) {
            double acc = 0.0;
            for (size_t k = 0; k < K; k++) {
                acc += A(i, k) * B(k, j);
            }
            C(i, j) = alpha * acc + beta * C(i, j);
        }
    }
}

void gemm_tn(const Matrix& A, const Matrix& B, Matrix& C, double alpha, double beta) {
    const size_t M = A.cols;
    const size_t K = A.rows;
    const size_t N = B.cols;
    for (size_t i = 0; i < M; i++) {
        for (size_t j = 0; j < N; j++) {
            double acc = 0.0;
            for (size_t k = 0; k < K; k++) {
                acc += A(k, i) * B(k, j);
            }
            C(i, j) = alpha * acc + beta * C(i, j);
        }
    }
}

void gemm_nt(const Matrix& A, const Matrix& B, Matrix& C, double alpha, double beta) {
    const size_t M = A.rows;
    const size_t K = A.cols;
    const size_t N = B.rows;
    for (size_t i = 0; i < M; i++) {
        for (size_t j = 0; j < N; j++) {
            double acc = 0.0;
            for (size_t k = 0; k < K; k++) {
                acc += A(i, k) * B(j, k);
            }
            C(i, j) = alpha * acc + beta * C(i, j);
        }
    }
}

bool invert_spd_damped(const Matrix& M, double damping, Matrix& L, Matrix& inv_out) {
    const size_t n = M.rows;
    double jitter = damping;
    bool ok = false;

    for (int attempt = 0; attempt < 4; attempt++) {
        L.zero();
        bool spd = true;
        for (size_t i = 0; i < n; i++) {
            for (size_t j = 0; j <= i; j++) {
                double sum = 0.5 * (M(i, j) + M(j, i));
                if (i == j) sum += jitter;
                for (size_t k = 0; k < j; k++) {
                    sum -= L(i, k) * L(j, k);
                }
                if (i == j) {
                    if (sum <= 1e-14) {
                        spd = false;
                        break;
                    }
                    L(i, j) = sqrt(sum);
                } else {
                    L(i, j) = sum / L(j, j);
                }
            }
            if (!spd) break;
        }
        if (spd) {
            ok = true;
            break;
        }
        jitter = (jitter < 1e-6) ? 1e-4 : jitter * 10.0;
    }

    if (!ok) {
        inv_out.set_identity();
        return false;
    }

    // Solve L * L^T * X = I column by column (exploiting symmetry)
    inv_out.zero();
    for (size_t col = 0; col < n; col++) {
        // Forward substitution: L * y = e_col (y_i = 0 for i < col)
        for (size_t i = col; i < n; i++) {
            double rhs = (i == col) ? 1.0 : 0.0;
            for (size_t k = col; k < i; k++) {
                rhs -= L(i, k) * inv_out(k, col);
            }
            inv_out(i, col) = rhs / L(i, i);
        }
        // Backward substitution: L^T * x = y
        for (size_t ii = n; ii-- > col;) {
            double rhs = inv_out(ii, col);
            for (size_t k = ii + 1; k < n; k++) {
                rhs -= L(k, ii) * inv_out(k, col);
            }
            inv_out(ii, col) = rhs / L(ii, ii);
        }
    }
    // Fill upper triangle by symmetry
    for (size_t i = 0; i < n; i++) {
        for (size_t j = i + 1; j < n; j++) {
            inv_out(i, j) = inv_out(j, i);
        }
    }
    return true;
}

double matrix_trace(const Matrix& M) {
    size_t n = M.rows < M.cols ? M.rows : M.cols;
    double tr = 0.0;
    for (size_t i = 0; i < n; i++) {
        tr += M(i, i);
    }
    return tr;
}

double matrix_dot(const Matrix& A, const Matrix& B) {
    size_t n = A.rows * A.cols;
    double sum = 0.0;
    for (size_t i = 0; i < n; i++) {
        sum += A.data[i] * B.data[i];
    }
    return sum;
}

double matrix_norm_sq(const Matrix& A) {
    return matrix_dot(A, A);
}

} // namespace kfac
