#include "simd_vec.h"
#include <wasm_simd128.h>

Vec4f simd_odd_interior(const Vec4f *v0, const Vec4f *v1, const Vec4f *opp0, const Vec4f *opp1) {
    v128_t a = wasm_v128_load(v0);
    v128_t b = wasm_v128_load(v1);
    v128_t c = wasm_v128_load(opp0);
    v128_t d = wasm_v128_load(opp1);
    v128_t res = wasm_f32x4_add(
        wasm_f32x4_mul(wasm_f32x4_add(a, b), wasm_f32x4_splat(0.375f)),
        wasm_f32x4_mul(wasm_f32x4_add(c, d), wasm_f32x4_splat(0.125f))
    );
    Vec4f out;
    wasm_v128_store(&out, res);
    out.w = 0.0f;
    return out;
}

Vec4f simd_odd_boundary(const Vec4f *v0, const Vec4f *v1) {
    v128_t a = wasm_v128_load(v0);
    v128_t b = wasm_v128_load(v1);
    v128_t res = wasm_f32x4_mul(wasm_f32x4_add(a, b), wasm_f32x4_splat(0.5f));
    Vec4f out;
    wasm_v128_store(&out, res);
    out.w = 0.0f;
    return out;
}

Vec4f simd_even_interior(const Vec4f *center, const Vec4f *ring_sum, float alpha, float beta) {
    v128_t c = wasm_v128_load(center);
    v128_t r = wasm_v128_load(ring_sum);
    v128_t res = wasm_f32x4_add(
        wasm_f32x4_mul(c, wasm_f32x4_splat(alpha)),
        wasm_f32x4_mul(r, wasm_f32x4_splat(beta))
    );
    Vec4f out;
    wasm_v128_store(&out, res);
    out.w = 0.0f;
    return out;
}

Vec4f simd_limit_normal(const Vec4f *t1, const Vec4f *t2) {
    v128_t a = wasm_v128_load(t1);
    v128_t b = wasm_v128_load(t2);
    /* Cross product in SIMD128 via swizzles (y,z,x) * (z,x,y) - (z,x,y) * (y,z,x) */
    v128_t a_yzx = wasm_i32x4_shuffle(a, a, 1, 2, 0, 3);
    v128_t b_zxy = wasm_i32x4_shuffle(b, b, 2, 0, 1, 3);
    v128_t a_zxy = wasm_i32x4_shuffle(a, a, 2, 0, 1, 3);
    v128_t b_yzx = wasm_i32x4_shuffle(b, b, 1, 2, 0, 3);
    v128_t cr = wasm_f32x4_sub(wasm_f32x4_mul(a_yzx, b_zxy), wasm_f32x4_mul(a_zxy, b_yzx));

    v128_t sq = wasm_f32x4_mul(cr, cr);
    float len2 = wasm_f32x4_extract_lane(sq, 0)
               + wasm_f32x4_extract_lane(sq, 1)
               + wasm_f32x4_extract_lane(sq, 2);
    Vec4f out;
    if (len2 <= 1e-24f) {
        out = (Vec4f){ 0.0f, 1.0f, 0.0f, 0.0f };
        return out;
    }
    float inv = 1.0f / __builtin_sqrtf(len2);
    v128_t norm = wasm_f32x4_mul(cr, wasm_f32x4_splat(inv));
    wasm_v128_store(&out, norm);
    out.w = 0.0f;
    return out;
}

void simd_cos_sin(float angle, float *out_cos, float *out_sin) {
    /* Range-reduce angle in [0, 2*pi] */
    const float TWO_PI = 6.28318530717958647692f;
    const float PI = 3.14159265358979323846f;
    float a = angle - TWO_PI * __builtin_floorf(angle / TWO_PI);
    float sign_c = 1.0f;
    float sign_s = 1.0f;
    if (a > PI) {
        a -= PI;
        sign_c = -1.0f;
        sign_s = -1.0f;
    }
    if (a > PI * 0.5f) {
        a = PI - a;
        sign_c = -sign_c;
    }
    float a2 = a * a;
    float s = a * (1.0f + a2 * (-1.0f / 6.0f + a2 * (1.0f / 120.0f - a2 / 5040.0f)));
    float c = 1.0f + a2 * (-0.5f + a2 * (1.0f / 24.0f - a2 / 720.0f));
    *out_cos = c * sign_c;
    *out_sin = s * sign_s;
}
