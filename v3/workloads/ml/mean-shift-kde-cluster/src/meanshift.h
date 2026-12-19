#ifndef MEANSHIFT_H
#define MEANSHIFT_H

#include <stdint.h>
#include <stddef.h>

#define MS_DIM 8
#define MS_NUM_POINTS 512
#define MS_HASH_CAP 2048

typedef struct {
    float *points;          // [n * MS_DIM]
    int32_t n;
} PointSet;

typedef struct {
    int32_t bucket_head[MS_HASH_CAP];
    int32_t cell_key[MS_HASH_CAP][4];
    int32_t next_point[MS_NUM_POINTS];
    float cell_size;
} SpatialGridHash;

typedef struct {
    float modes[MS_NUM_POINTS * MS_DIM];
    float mode_densities[MS_NUM_POINTS];
    int32_t mode_support[MS_NUM_POINTS];
    int32_t labels[MS_NUM_POINTS];
    int32_t num_modes;
    float avg_log_density;
    float mean_shift_steps;
} MeanShiftResult;

void grid_hash_build(SpatialGridHash *grid, const float *points, int32_t n, float cell_size);

void meanshift_cluster(
    const PointSet *pts,
    const SpatialGridHash *grid,
    float bandwidth,
    float merge_radius,
    int32_t max_iters,
    MeanShiftResult *out
);

#endif
