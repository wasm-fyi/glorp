#ifndef GLORP_SCHUR_HESSENBERG_HPP
#define GLORP_SCHUR_HESSENBERG_HPP

#include "matrix.hpp"

namespace schur {

/*
 * Householder reduction of A[ilo..ihi, ilo..ihi] to upper Hessenberg form H
 * with explicit accumulation of orthogonal matrix Q such that A = Q * H * Q^T.
 * Mirrors LAPACK DGEHRD + DORGHR.
 */
void reduce_to_hessenberg(DenseMatrix& H, DenseMatrix& Q, int ilo, int ihi);

} /* namespace schur */

#endif /* GLORP_SCHUR_HESSENBERG_HPP */
