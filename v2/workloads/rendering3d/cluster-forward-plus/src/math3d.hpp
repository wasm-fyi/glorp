#pragma once

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>

struct Vec3 {
    float x, y, z;
    Vec3() : x(0.0f), y(0.0f), z(0.0f) {}
    Vec3(float x_, float y_, float z_) : x(x_), y(y_), z(z_) {}
    Vec3 operator+(const Vec3& o) const { return Vec3(x + o.x, y + o.y, z + o.z); }
    Vec3 operator-(const Vec3& o) const { return Vec3(x - o.x, y - o.y, z - o.z); }
    Vec3 operator*(float s) const { return Vec3(x * s, y * s, z * s); }
    Vec3 operator*(const Vec3& o) const { return Vec3(x * o.x, y * o.y, z * o.z); }
};

inline float dot(const Vec3& a, const Vec3& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline Vec3 cross(const Vec3& a, const Vec3& b) {
    return Vec3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

inline Vec3 normalize(const Vec3& v) {
    float l2 = dot(v, v);
    if (l2 < 1e-12f) return Vec3(0.0f, 1.0f, 0.0f);
    float inv = 1.0f / sqrtf(l2);
    return Vec3(v.x * inv, v.y * inv, v.z * inv);
}

inline float fminf_safe(float a, float b) { return a < b ? a : b; }
inline float fmaxf_safe(float a, float b) { return a > b ? a : b; }
inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

struct Camera {
    Vec3 pos;
    Vec3 forward;
    Vec3 right;
    Vec3 up;
    float near_z;
    float far_z;
    float tan_half_fov;
    float aspect;

    Vec3 world_to_view(const Vec3& p) const {
        Vec3 d = p - pos;
        // Right-handed view space: +X right, +Y up, -Z forward
        return Vec3(dot(d, right), dot(d, up), -dot(d, forward));
    }

    Vec3 dir_world_to_view(const Vec3& v) const {
        return Vec3(dot(v, right), dot(v, up), -dot(v, forward));
    }
};
