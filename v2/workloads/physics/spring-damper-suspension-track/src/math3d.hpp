#pragma once

#include <math.h>
#include <stdint.h>
#include <wasm_simd128.h>

namespace sim {

struct Vec3 {
    float x, y, z;
};

struct Quat {
    float x, y, z, w;
};

struct Mat3 {
    float m[9];
};

inline Vec3 v3(float x, float y, float z) { return {x, y, z}; }
inline Vec3 operator+(Vec3 a, Vec3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec3 operator-(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3 operator*(Vec3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
inline Vec3 operator*(float s, Vec3 a) { return {a.x * s, a.y * s, a.z * s}; }
inline Vec3& operator+=(Vec3& a, Vec3 b) { a.x += b.x; a.y += b.y; a.z += b.z; return a; }
inline Vec3& operator-=(Vec3& a, Vec3 b) { a.x -= b.x; a.y -= b.y; a.z -= b.z; return a; }
inline Vec3& operator*=(Vec3& a, float s) { a.x *= s; a.y *= s; a.z *= s; return a; }

inline float dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline Vec3 cross(Vec3 a, Vec3 b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}
inline float len_sq(Vec3 a) { return dot(a, a); }
inline float len(Vec3 a) { return sqrtf(len_sq(a)); }
inline Vec3 normalize(Vec3 a) {
    float l = len(a);
    return l > 1e-8f ? a * (1.0f / l) : v3(0.0f, 1.0f, 0.0f);
}

inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}
inline float maxf(float a, float b) { return a > b ? a : b; }
inline float minf(float a, float b) { return a < b ? a : b; }

inline Quat quat_identity() { return {0.0f, 0.0f, 0.0f, 1.0f}; }

inline Quat quat_normalize(Quat q) {
    float l = sqrtf(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
    if (l < 1e-8f) return quat_identity();
    float inv = 1.0f / l;
    return {q.x * inv, q.y * inv, q.z * inv, q.w * inv};
}

inline Quat quat_integrate(Quat q, Vec3 omega, float dt) {
    float h = 0.5f * dt;
    float ox = omega.x * h, oy = omega.y * h, oz = omega.z * h;
    Quat nq{
        q.x + (ox * q.w + oy * q.z - oz * q.y),
        q.y + (oy * q.w + oz * q.x - ox * q.z),
        q.z + (oz * q.w + ox * q.y - oy * q.x),
        q.w - (ox * q.x + oy * q.y + oz * q.z)
    };
    return quat_normalize(nq);
}

inline Mat3 quat_to_mat3(Quat q) {
    float xx = q.x * q.x, yy = q.y * q.y, zz = q.z * q.z;
    float xy = q.x * q.y, xz = q.x * q.z, yz = q.y * q.z;
    float wx = q.w * q.x, wy = q.w * q.y, wz = q.w * q.z;
    return {{
        1.0f - 2.0f * (yy + zz), 2.0f * (xy - wz), 2.0f * (xz + wy),
        2.0f * (xy + wz), 1.0f - 2.0f * (xx + zz), 2.0f * (yz - wx),
        2.0f * (xz - wy), 2.0f * (yz + wx), 1.0f - 2.0f * (xx + yy)
    }};
}

inline Vec3 mat3_mul(const Mat3& m, Vec3 v) {
    return {
        m.m[0] * v.x + m.m[1] * v.y + m.m[2] * v.z,
        m.m[3] * v.x + m.m[4] * v.y + m.m[5] * v.z,
        m.m[6] * v.x + m.m[7] * v.y + m.m[8] * v.z
    };
}

inline Mat3 world_inv_inertia(const Mat3& R, Vec3 inv_I) {
    Mat3 out{};
    for (int r = 0; r < 3; r++) {
        float r0 = R.m[r * 3 + 0] * inv_I.x;
        float r1 = R.m[r * 3 + 1] * inv_I.y;
        float r2 = R.m[r * 3 + 2] * inv_I.z;
        for (int c = 0; c < 3; c++) {
            out.m[r * 3 + c] = r0 * R.m[c * 3 + 0] + r1 * R.m[c * 3 + 1] + r2 * R.m[c * 3 + 2];
        }
    }
    return out;
}

// SIMD128 4-wide spring-damper force evaluator
inline v128_t simd_spring_damper_4(v128_t disp, v128_t vel, float k, float c) {
    v128_t vk = wasm_f32x4_splat(k);
    v128_t vc = wasm_f32x4_splat(c);
    return wasm_f32x4_sub(wasm_f32x4_mul(vk, disp), wasm_f32x4_mul(vc, vel));
}

} // namespace sim
