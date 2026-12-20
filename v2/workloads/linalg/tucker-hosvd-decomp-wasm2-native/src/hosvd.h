#ifndef HOSVD_H
#define HOSVD_H

#include "tensor.h"

typedef struct {
    Tensor core;
    double *factors[TENSOR_MAX_DIMS];     // U^{(n)} of shape orig_dims[n] x ranks[n] (row-major)
    size_t orig_dims[TENSOR_MAX_DIMS];
    size_t ranks[TENSOR_MAX_DIMS];
    double discarded_sq;                 // Sum of squared discarded singular values
    double max_ortho_err;
} TuckerDecomp;

/// Sequentially Truncated HOSVD (ST-HOSVD) with explicit target ranks.
TuckerDecomp st_hosvd_fixed_rank(const Tensor *x, const size_t *target_ranks);

/// Reconstructs X_hat = G x_0 U^{(0)} x_1 U^{(1)} ... x_{d-1} U^{(d-1)}.
Tensor tucker_reconstruct(const TuckerDecomp *tucker);

#endif
