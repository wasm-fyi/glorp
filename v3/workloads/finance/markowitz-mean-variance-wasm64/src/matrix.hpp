#ifndef MARKOWITZ_MATRIX_HPP
#define MARKOWITZ_MATRIX_HPP

#include <stddef.h>
#include <stdint.h>

namespace markowitz {

static constexpr size_t MAX_ASSETS = 36;
static constexpr size_t MAX_KKT = MAX_ASSETS + 4;

struct SymMatrix {
    size_t n = 0;
    double *data = nullptr; // n * n row-major

    void alloc(size_t dim);
    inline double at(size_t r, size_t c) const { return data[r * n + c]; }
    inline double &at(size_t r, size_t c) { return data[r * n + c]; }
};

struct ReturnPanel {
    size_t T = 0; // observations
    size_t N = 0; // assets
    double *returns = nullptr; // T * N row-major (daily simple/log returns)
    double *mean_ann = nullptr; // N annualized expected returns
};

/// Computes sample mean and Ledoit-Wolf shrinkage covariance (annualized by 252)
/// toward the constant-correlation target matrix F.
double estimate_ledoit_wolf_cov(const ReturnPanel &panel, SymMatrix &cov_out);

/// Matrix-vector product: y = A * x
void matvec(const SymMatrix &A, const double *x, double *y);

/// Quadratic form: x^T * A * x
double quad_form(const SymMatrix &A, const double *x);

/// Dot product of length n
double dot(const double *a, const double *b, size_t n);

/// Solves a symmetric indefinite linear system K * sol = rhs of dimension m <= MAX_KKT
/// using Gaussian elimination with complete/partial pivoting and diagonal jitter fallback.
bool solve_linear_system(size_t m, double *K, const double *rhs, double *sol);

} // namespace markowitz

#endif
