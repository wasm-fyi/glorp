#ifndef SIMD_SPRINGS_H
#define SIMD_SPRINGS_H

#include <stdint.h>

void ms_simd_init_forces(
    int32_t count,
    float gx, float gy, float gz,
    const float* mass,
    float* fx, float* fy, float* fz
);

void ms_simd_eval_springs(
    int32_t num_springs,
    const int32_t* idx_a,
    const int32_t* idx_b,
    const float* rest_len,
    const float* stiffness,
    const float* damping,
    const float* px, const float* py, const float* pz,
    const float* vx, const float* vy, const float* vz,
    float* fx, float* fy, float* fz
);

void ms_simd_rk4_stage_prep(
    int32_t count,
    float scale,
    const float* inv_mass,
    const float* p0x, const float* p0y, const float* p0z,
    const float* v0x, const float* v0y, const float* v0z,
    const float* kp_x, const float* kp_y, const float* kp_z,
    const float* kv_x, const float* kv_y, const float* kv_z,
    float* p_out_x, float* p_out_y, float* p_out_z,
    float* v_out_x, float* v_out_y, float* v_out_z
);

void ms_simd_rk4_combine(
    int32_t count,
    float dt_sixth,
    const float* inv_mass,
    float* px, float* py, float* pz,
    float* vx, float* vy, float* vz,
    const float* k1p_x, const float* k1p_y, const float* k1p_z,
    const float* k2p_x, const float* k2p_y, const float* k2p_z,
    const float* k3p_x, const float* k3p_y, const float* k3p_z,
    const float* k4p_x, const float* k4p_y, const float* k4p_z,
    const float* k1v_x, const float* k1v_y, const float* k1v_z,
    const float* k2v_x, const float* k2v_y, const float* k2v_z,
    const float* k3v_x, const float* k3v_y, const float* k3v_z,
    const float* k4v_x, const float* k4v_y, const float* k4v_z
);

uint64_t ms_simd_quantize_hash(
    int32_t count,
    const float* px, const float* py, const float* pz,
    uint64_t seed
);

#endif
