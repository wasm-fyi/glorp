#ifndef RS_SIMD_H
#define RS_SIMD_H

#include <stdint.h>

/* Check 4 candidate poses (front/rear axle circle centers) against 2D distance map using SIMD128.
 * Returns bitmask (bits 0..3) of collision-free poses. */
int rs_check_clearance_4(
    const float *dist_grid,
    int grid_w,
    int grid_h,
    float inv_res,
    float veh_rad,
    const float *xs,
    const float *ys,
    const float *coss,
    const float *sins,
    float front_off,
    float rear_off
);

/* Compute 4 Reeds-Shepp LSL/LSR candidate lengths simultaneously using SIMD128. */
void rs_eval_lengths_4(
    const float *xs,
    const float *ys,
    const float *phis,
    float *out_lens
);

#endif
