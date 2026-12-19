#ifndef TGS_SIMD_BATCH_H
#define TGS_SIMD_BATCH_H

#include <stdint.h>

void tgs_simd_integrate_velocities(
    int32_t count,
    float gx_dt,
    float gy_dt,
    float lin_damp_factor,
    float ang_damp_factor,
    const float* inv_mass,
    float* vel_x,
    float* vel_y,
    float* omega
);

void tgs_simd_integrate_positions(
    int32_t count,
    float h,
    const float* inv_mass,
    const float* vel_x,
    const float* vel_y,
    const float* omega,
    float* pos_x,
    float* pos_y,
    float* delta_pos_x,
    float* delta_pos_y,
    float* delta_angle,
    float* rot_c,
    float* rot_s
);

void tgs_simd_compute_aabbs(
    int32_t count,
    const float* pos_x,
    const float* pos_y,
    const float* rot_c,
    const float* rot_s,
    const float* half_w,
    const float* half_h,
    float* aabb_min_x,
    float* aabb_min_y,
    float* aabb_max_x,
    float* aabb_max_y
);

void tgs_simd_scale_impulses(
    int32_t count,
    float scale,
    float* impulse_n,
    float* impulse_t
);

#endif
