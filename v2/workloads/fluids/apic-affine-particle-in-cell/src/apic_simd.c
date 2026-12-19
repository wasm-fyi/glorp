#include "apic_simd.h"
#include <wasm_simd128.h>

float simd_dot_f32(const float* a, const float* b, int32_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vb));
    }
    float sum = wasm_f32x4_extract_lane(acc, 0)
              + wasm_f32x4_extract_lane(acc, 1)
              + wasm_f32x4_extract_lane(acc, 2)
              + wasm_f32x4_extract_lane(acc, 3);
    for (; i < n; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

void simd_axpy_f32(float* y, float alpha, const float* x, int32_t n) {
    v128_t va = wasm_f32x4_splat(alpha);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vy = wasm_v128_load(y + i);
        v128_t vx = wasm_v128_load(x + i);
        wasm_v128_store(y + i, wasm_f32x4_add(vy, wasm_f32x4_mul(va, vx)));
    }
    for (; i < n; i++) {
        y[i] += alpha * x[i];
    }
}

void simd_xpby_f32(float* p, const float* z, float beta, int32_t n) {
    v128_t vb = wasm_f32x4_splat(beta);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vz = wasm_v128_load(z + i);
        wasm_v128_store(p + i, wasm_f32x4_add(vz, wasm_f32x4_mul(vb, vp)));
    }
    for (; i < n; i++) {
        p[i] = z[i] + beta * p[i];
    }
}

void simd_bspline_base_idx(
    float qx, float qy, float qz,
    int32_t max_i, int32_t max_j, int32_t max_k,
    int32_t* out_ijk
) {
    v128_t q = wasm_f32x4_make(qx, qy, qz, 0.0f);
    v128_t half = wasm_f32x4_splat(0.5f);
    v128_t coord = wasm_f32x4_sub(q, half);
    // Floor via f32x4.floor + saturating float-to-int conversion (i32x4.trunc_sat_f32x4_s)
    v128_t fl = wasm_f32x4_floor(coord);
    v128_t idx = wasm_i32x4_trunc_sat_f32x4(fl);
    v128_t lo = wasm_i32x4_splat(0);
    v128_t hi = wasm_i32x4_make(max_i, max_j, max_k, 0);
    v128_t clamped = wasm_i32x4_min(wasm_i32x4_max(idx, lo), hi);
    out_ijk[0] = wasm_i32x4_extract_lane(clamped, 0);
    out_ijk[1] = wasm_i32x4_extract_lane(clamped, 1);
    out_ijk[2] = wasm_i32x4_extract_lane(clamped, 2);
}

float simd_affine_vel(float vp, const float* c_row4, float dx, float dy, float dz) {
    v128_t c = wasm_v128_load(c_row4);
    v128_t d = wasm_f32x4_make(dx, dy, dz, 0.0f);
    v128_t prod = wasm_f32x4_mul(c, d);
    return vp + wasm_f32x4_extract_lane(prod, 0)
              + wasm_f32x4_extract_lane(prod, 1)
              + wasm_f32x4_extract_lane(prod, 2);
}

void simd_accum_c_row(float* c_row4, float scale_w_v, float dx, float dy, float dz) {
    v128_t c = wasm_v128_load(c_row4);
    v128_t d = wasm_f32x4_make(dx, dy, dz, 0.0f);
    v128_t s = wasm_f32x4_splat(scale_w_v);
    wasm_v128_store(c_row4, wasm_f32x4_add(c, wasm_f32x4_mul(s, d)));
}
