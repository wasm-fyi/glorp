#ifndef NYSTROM_EIG_PINV_HPP
#define NYSTROM_EIG_PINV_HPP

#include "matrix.hpp"

namespace nystrom {

struct SymFactorResult {
    DenseMatrix W_pinv;      // m x m regularized pseudoinverse W^+
    DenseMatrix W_inv_sqrt;  // m x m symmetric W^{-1/2} so Z = C * W^{-1/2} gives K_hat = Z * Z^T
    DoubleVec eigenvalues;   // m descending eigenvalues of W
    size_t kept_rank = 0;
    int sweeps = 0;
};

/* Symmetric Jacobi eigendecomposition + regularized pseudoinverse and inverse square root of W. */
SymFactorResult factor_symmetric_core(const DenseMatrix& W, double rel_tol, double reg_eps);

/* Solves SPD linear system A * x = b via Cholesky factorization L * L^T = A. */
bool cholesky_solve(const DenseMatrix& A, const DoubleVec& b, DoubleVec& x);

} // namespace nystrom

#endif
