#pragma once

#include <stddef.h>
#include <stdint.h>

namespace kfac {

struct Matrix {
    size_t rows = 0;
    size_t cols = 0;
    double* data = nullptr;

    Matrix() = default;
    Matrix(size_t r, size_t c);
    void resize(size_t r, size_t c);
    void zero();
    void set_identity();

    inline double& operator()(size_t r, size_t c) { return data[r * cols + c]; }
    inline double operator()(size_t r, size_t c) const { return data[r * cols + c]; }
};

// C = alpha * A * B + beta * C
void gemm_nn(const Matrix& A, const Matrix& B, Matrix& C, double alpha = 1.0, double beta = 0.0);

// C = alpha * A^T * B + beta * C
void gemm_tn(const Matrix& A, const Matrix& B, Matrix& C, double alpha = 1.0, double beta = 0.0);

// C = alpha * A * B^T + beta * C
void gemm_nt(const Matrix& A, const Matrix& B, Matrix& C, double alpha = 1.0, double beta = 0.0);

// Computes Cholesky decomposition L * L^T = M + damping * I (lower triangular L),
// then solves M_damped^{-1} into inv_out using forward/backward substitution.
// Returns true if SPD factorization succeeded without fallback.
bool invert_spd_damped(const Matrix& M, double damping, Matrix& work_L, Matrix& inv_out);

double matrix_trace(const Matrix& M);
double matrix_dot(const Matrix& A, const Matrix& B);
double matrix_norm_sq(const Matrix& A);

} // namespace kfac
