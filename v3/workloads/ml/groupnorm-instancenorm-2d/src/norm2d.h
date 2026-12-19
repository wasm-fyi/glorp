#ifndef NORM2D_H
#define NORM2D_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int32_t n;
    int32_t c;
    int32_t h;
    int32_t w;
    float *data;
} TensorNCHW;

void norm2d_groupnorm_silu(const TensorNCHW *in, TensorNCHW *out,
                           const float *gamma, const float *beta,
                           int32_t num_groups, float eps, bool apply_silu,
                           float *stats_out);

#endif /* NORM2D_H */
