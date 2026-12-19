#pragma once

#include <wasm_simd128.h>
#include <stdint.h>
#include <math.h>

struct alignas(16) Vec4 {
    float x, y, z, w;

    Vec4() : x(0.0f), y(0.0f), z(0.0f), w(0.0f) {}
    Vec4(float x_, float y_, float z_, float w_ = 0.0f) : x(x_), y(y_), z(z_), w(w_) {}

    inline v128_t load() const { return wasm_v128_load(this); }
    inline void store(v128_t v) { wasm_v128_store(this, v); }
};

inline Vec4 operator+(const Vec4& a, const Vec4& b) {
    Vec4 r;
    r.store(wasm_f32x4_add(a.load(), b.load()));
    return r;
}

inline Vec4 operator-(const Vec4& a, const Vec4& b) {
    Vec4 r;
    r.store(wasm_f32x4_sub(a.load(), b.load()));
    return r;
}

inline Vec4 operator*(const Vec4& a, float s) {
    Vec4 r;
    r.store(wasm_f32x4_mul(a.load(), wasm_f32x4_splat(s)));
    return r;
}

inline float dot3(const Vec4& a, const Vec4& b) {
    v128_t prod = wasm_f32x4_mul(a.load(), b.load());
    float p0 = wasm_f32x4_extract_lane(prod, 0);
    float p1 = wasm_f32x4_extract_lane(prod, 1);
    float p2 = wasm_f32x4_extract_lane(prod, 2);
    return p0 + p1 + p2;
}

inline Vec4 cross3(const Vec4& a, const Vec4& b) {
    // a.yzx * b.zxy - a.zxy * b.yzx via i32x4.shuffle
    v128_t va = a.load();
    v128_t vb = b.load();
    v128_t a_yzx = wasm_i32x4_shuffle(va, va, 1, 2, 0, 3);
    v128_t b_zxy = wasm_i32x4_shuffle(vb, vb, 2, 0, 1, 3);
    v128_t a_zxy = wasm_i32x4_shuffle(va, va, 2, 0, 1, 3);
    v128_t b_yzx = wasm_i32x4_shuffle(vb, vb, 1, 2, 0, 3);
    Vec4 r;
    r.store(wasm_f32x4_sub(wasm_f32x4_mul(a_yzx, b_zxy), wasm_f32x4_mul(a_zxy, b_yzx)));
    r.w = 0.0f;
    return r;
}

inline Vec4 mulDiag(const Vec4& a, const Vec4& invI) {
    Vec4 r;
    r.store(wasm_f32x4_mul(a.load(), invI.load()));
    return r;
}

inline uint32_t f32Bits(float f) {
    union { float f; uint32_t u; } u{f};
    return u.u;
}
