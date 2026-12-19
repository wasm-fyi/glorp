#ifndef GLORP_SCHUR_REORDER_HPP
#define GLORP_SCHUR_REORDER_HPP

#include "matrix.hpp"

namespace schur {

struct ReorderStats {
    int n_swaps = 0;
    int stable_dim = 0;
    int blocks_1x1 = 0;
    int blocks_2x2 = 0;
    bool quasi_tri_ok = true;
};

/* Extract eigenvalues (wr[i], wi[i]) from real quasi-triangular Schur matrix T. */
void extract_eigenvalues(const DenseMatrix& T, double* wr, double* wi);

/*
 * Reorder real Schur decomposition A = Z * T * Z^T so that all eigenvalues
 * belonging to the continuous-time stable invariant subspace (Re(lambda) < 0)
 * occupy the leading diagonal blocks of T and leading columns of Z.
 * Mirrors LAPACK DTREXC / DLAEXC using small Sylvester solves + Householder QR.
 */
ReorderStats reorder_stable_subspace(DenseMatrix& T, DenseMatrix& Z);

/* Compute invariant subspace residual ||A * Z_s - Z_s * T_ss||_F / max(||A||_F, eps). */
double invariant_subspace_residual(const DenseMatrix& A, const DenseMatrix& Z, const DenseMatrix& T, int sdim);

} /* namespace schur */

#endif /* GLORP_SCHUR_REORDER_HPP */
