#ifndef WORLEY_H
#define WORLEY_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    METRIC_EUCLIDEAN = 0,
    METRIC_MANHATTAN = 1,
    METRIC_CHEBYSHEV = 2,
} WorleyMetric;

typedef struct {
    float f1[4];
    float f2[4];
} Worley4;

void worley_eval_row4(
    float y,
    float x_start,
    float x_step,
    float jitter,
    int period,
    uint32_t seed,
    WorleyMetric metric,
    Worley4 *out
);

float worley_smin(float a, float b, float k);

#endif
