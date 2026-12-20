#ifndef SVD_JACOBI_H
#define SVD_JACOBI_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    size_t m;
    size_t n;
    size_t r; /* min(m, n) */
    double *U; /* m x r row-major */
    double *S; /* r descending singular values */
    double *V; /* n x r row-major */
    int sweeps;
} ThinSvd;

/* Computes thin SVD A = U * diag(S) * V^T using one-sided Hestenes-Jacobi rotations. */
int compute_thin_svd(const double *A, size_t m, size_t n, ThinSvd *out);

#endif
