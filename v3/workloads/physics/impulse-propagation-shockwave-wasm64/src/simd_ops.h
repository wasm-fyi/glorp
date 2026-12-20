#ifndef SHOCK_SIMD_OPS_H
#define SHOCK_SIMD_OPS_H

#include <stdint.h>

void shock_simd_integrate_vel(
    int32_t count,
    float gy_dt,
    float lin_damp,
    float ang_damp,
    const float* inv_mass,
    float* vel_x,
    float* vel_y,
    float* omega
);

void shock_simd_integrate_pos(
    int32_t count,
    float dt,
    const float* inv_mass,
    const float* vel_x,
    const float* vel_y,
    const float* omega,
    float* pos_x,
    float* pos_y,
    float* rot_c,
    float* rot_s
);

void shock_simd_compute_aabbs(
    int32_t count,
    const float* pos_x,
    const float* pos_y,
    const float* rot_c,
    const float* rot_s,
    const float* half_w,
    const float* half_h,
    float* min_x,
    float* min_y,
    float* max_x,
    float* max_y
);

#endif
