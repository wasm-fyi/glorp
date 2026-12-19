#pragma once
#include <stdint.h>

// SIMD128 dot product & saxpy helpers for PCG pressure solver on 3D MAC grid
float simd_dot_f32(const float* a, const float* b, int32_t n);
void simd_axpy_f32(float* y, float alpha, const float* x, int32_t n);
void simd_xpby_f32(float* p, const float* z, float beta, int32_t n);

// Compute base quadratic B-spline cell index floor(q - 0.5) using saturating float-to-int + SIMD128
void simd_bspline_base_idx(
    float qx, float qy, float qz,
    int32_t max_i, int32_t max_j, int32_t max_k,
    int32_t* out_ijk
);

// Evaluate SIMD128 affine velocity contribution: v_p + dot(c_row, d)
// where c_row = [c0, c1, c2, 0] and d = [dx, dy, dz, 0]
float simd_affine_vel(float vp, const float* c_row4, float dx, float dy, float dz);

// Accumulate SIMD128 G2P affine gradient row: c_row4 += scale_w_v * [dx, dy, dz, 0]
void simd_accum_c_row(float* c_row4, float scale_w_v, float dx, float dy, float dz);
