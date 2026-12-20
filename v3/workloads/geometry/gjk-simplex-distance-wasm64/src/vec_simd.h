#ifndef VEC_SIMD_H
#define VEC_SIMD_H

#include <wasm_simd128.h>
#include <math.h>
#include <stdint.h>

static inline v128_t v3_make(float x, float y, float z) {
    return wasm_f32x4_make(x, y, z, 0.0f);
}

static inline v128_t v3_add(v128_t a, v128_t b) {
    return wasm_f32x4_add(a, b);
}

static inline v128_t v3_sub(v128_t a, v128_t b) {
    return wasm_f32x4_sub(a, b);
}

static inline v128_t v3_scale(v128_t a, float s) {
    return wasm_f32x4_mul(a, wasm_f32x4_splat(s));
}

static inline v128_t v3_neg(v128_t a) {
    return wasm_f32x4_neg(a);
}

static inline float v3_dot(v128_t a, v128_t b) {
    v128_t prod = wasm_f32x4_mul(a, b);
    v128_t yxz = wasm_i32x4_shuffle(prod, prod, 1, 0, 2, 3);
    v128_t sum_xy = wasm_f32x4_add(prod, yxz);
    v128_t z_lane = wasm_i32x4_shuffle(prod, prod, 2, 2, 2, 2);
    v128_t total = wasm_f32x4_add(sum_xy, z_lane);
    return wasm_f32x4_extract_lane(total, 0);
}

static inline float v3_norm2(v128_t a) {
    return v3_dot(a, a);
}

static inline v128_t v3_cross(v128_t a, v128_t b) {
    v128_t a_yzx = wasm_i32x4_shuffle(a, a, 1, 2, 0, 3);
    v128_t b_zxy = wasm_i32x4_shuffle(b, b, 2, 0, 1, 3);
    v128_t a_zxy = wasm_i32x4_shuffle(a, a, 2, 0, 1, 3);
    v128_t b_yzx = wasm_i32x4_shuffle(b, b, 1, 2, 0, 3);
    return wasm_f32x4_sub(wasm_f32x4_mul(a_yzx, b_zxy), wasm_f32x4_mul(a_zxy, b_yzx));
}

static inline uint64_t v3_quantize_hash(uint64_t h, v128_t v, float scale) {
    v128_t scaled = wasm_f32x4_mul(v, wasm_f32x4_splat(scale));
    v128_t q = wasm_i32x4_trunc_sat_f32x4(scaled);
    uint64_t lo = (uint64_t)wasm_i64x2_extract_lane(q, 0);
    uint64_t hi = (uint64_t)wasm_i64x2_extract_lane(q, 1);
    h = (h ^ lo) * 1099511628211ULL;
    h = (h ^ hi) * 1099511628211ULL;
    return h;
}

#endif /* VEC_SIMD_H */
