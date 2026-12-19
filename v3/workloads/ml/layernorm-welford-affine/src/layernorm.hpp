#ifndef LAYERNORM_HPP
#define LAYERNORM_HPP

#include <stddef.h>
#include <stdint.h>

extern "C" {
void ln_throw_bad_row(int32_t row_idx);
int32_t ln_run_checked_row(int32_t row_idx, const float *x, float *y,
                           const float *gamma, const float *beta,
                           int32_t dim, float eps);
int32_t ln_kernel_welford_row(int32_t row_idx, const float *x, float *y,
                              const float *gamma, const float *beta,
                              int32_t dim, float eps);
}

void layernorm_welford_batch(const float *x, float *y,
                             const float *gamma, const float *beta,
                             int32_t num_rows, int32_t dim, float eps,
                             uint64_t *stats_hash);

#endif // LAYERNORM_HPP
