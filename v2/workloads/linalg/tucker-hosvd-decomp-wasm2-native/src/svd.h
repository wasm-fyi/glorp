#ifndef SVD_H
#define SVD_H

#include <stddef.h>

/// Computes left singular vectors U (m x min(m, n), row-major) and singular values
/// sigma[0..min(m, n)-1] sorted descending for row-major matrix A (m x n).
/// Uses Householder LQ reduction when m < n, followed by one-sided Jacobi SVD.
void compute_left_svd(const double *a, size_t m, size_t n, double *u_out, double *sigma_out);

/// Transposes matrix A (rows x cols) into out (cols x rows).
void mat_transpose(const double *a, size_t rows, size_t cols, double *out);

/// Checks max |U^T * U - I_r| over an m x r matrix U.
double check_orthonormal(const double *u, size_t m, size_t r);

#endif
