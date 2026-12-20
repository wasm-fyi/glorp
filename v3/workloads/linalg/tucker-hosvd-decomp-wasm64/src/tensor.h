#ifndef TENSOR_H
#define TENSOR_H

#include <stddef.h>
#include <stdint.h>

#define TENSOR_MAX_DIMS 4

typedef struct {
    size_t ndim;
    size_t dims[TENSOR_MAX_DIMS];
    size_t numel;
    double *data;
} Tensor;

Tensor tensor_alloc(size_t ndim, const size_t *dims);
Tensor tensor_clone(const Tensor *src);

/// Unfolds tensor along `mode` into row-major matrix of shape (dims[mode]) x (numel / dims[mode]).
void tensor_unfold_mode(const Tensor *t, size_t mode, double *mat_out, size_t *rows_out, size_t *cols_out);

/// Computes n-mode tensor-matrix product: Y = X x_mode M, where M is (new_dim x dims[mode]) row-major.
Tensor tensor_ttm(const Tensor *x, size_t mode, const double *mat, size_t new_dim);

/// Computes Frobenius norm ||T||_F.
double tensor_frob_norm(const Tensor *t);

/// Computes squared Frobenius norm ||A - B||_F^2 (same shapes).
double tensor_diff_sq(const Tensor *a, const Tensor *b);

#endif
