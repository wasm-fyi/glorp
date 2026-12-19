#ifndef KABSCH_SIMD_H
#define KABSCH_SIMD_H

#include <stdint.h>

typedef struct {
    float x;
    float y;
    float z;
    float w;
} __attribute__((aligned(16))) Vec4;

void kabsch_centroid_f32(const Vec4 *pts, int32_t n, float *out_cx, float *out_cy, float *out_cz);

void kabsch_covariance_f32(
    const Vec4 *p,
    const Vec4 *q,
    const float *weights,
    int32_t n,
    float pcx, float pcy, float pcz,
    float qcx, float qcy, float qcz,
    double *out_cov9
);

double kabsch_transform_rmsd_f32(
    const Vec4 *p,
    const Vec4 *q,
    int32_t n,
    const float *rot9,
    float pcx, float pcy, float pcz,
    float qcx, float qcy, float qcz,
    float *out_dists
);

void kabsch_quantize_scores_i32(const float *scores4, int32_t *out4);

#endif
