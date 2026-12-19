#ifndef METRIC_H
#define METRIC_H

#include <stdint.h>
#include <stddef.h>

#define DIMS 12
#define NUM_POINTS 1536
#define NUM_QUERIES 96
#define KNN_K 8

float metric_dist_simd(const float *a, const float *b);

#endif
