#pragma once

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>

struct Vec3 {
    float x, y, z;

    Vec3() : x(0.0f), y(0.0f), z(0.0f) {}
    Vec3(float x_, float y_, float z_) : x(x_), y(y_), z(z_) {}

    Vec3 operator+(const Vec3& b) const { return Vec3(x + b.x, y + b.y, z + b.z); }
    Vec3 operator-(const Vec3& b) const { return Vec3(x - b.x, y - b.y, z - b.z); }
    Vec3 operator*(float s) const { return Vec3(x * s, y * s, z * s); }
    Vec3 operator*(const Vec3& b) const { return Vec3(x * b.x, y * b.y, z * b.z); }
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

inline float length(const Vec3& v) {
    return sqrtf(dot(v, v));
}

inline Vec3 normalize(const Vec3& v) {
    float l = length(v);
    if (l < 1e-8f) return Vec3(0.0f, 1.0f, 0.0f);
    float inv = 1.0f / l;
    return Vec3(v.x * inv, v.y * inv, v.z * inv);
}

inline float fminf_safe(float a, float b) { return a < b ? a : b; }
inline float fmaxf_safe(float a, float b) { return a > b ? a : b; }
inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

struct AABB {
    Vec3 bmin;
    Vec3 bmax;

    static AABB empty() {
        return AABB{Vec3(1e30f, 1e30f, 1e30f), Vec3(-1e30f, -1e30f, -1e30f)};
    }

    void expand(const Vec3& p) {
        bmin.x = fminf_safe(bmin.x, p.x);
        bmin.y = fminf_safe(bmin.y, p.y);
        bmin.z = fminf_safe(bmin.z, p.z);
        bmax.x = fmaxf_safe(bmax.x, p.x);
        bmax.y = fmaxf_safe(bmax.y, p.y);
        bmax.z = fmaxf_safe(bmax.z, p.z);
    }

    void expand(const AABB& o) {
        bmin.x = fminf_safe(bmin.x, o.bmin.x);
        bmin.y = fminf_safe(bmin.y, o.bmin.y);
        bmin.z = fminf_safe(bmin.z, o.bmin.z);
        bmax.x = fmaxf_safe(bmax.x, o.bmax.x);
        bmax.y = fmaxf_safe(bmax.y, o.bmax.y);
        bmax.z = fmaxf_safe(bmax.z, o.bmax.z);
    }

    float surface_area() const {
        float dx = fmaxf_safe(0.0f, bmax.x - bmin.x);
        float dy = fmaxf_safe(0.0f, bmax.y - bmin.y);
        float dz = fmaxf_safe(0.0f, bmax.z - bmin.z);
        return 2.0f * (dx * dy + dy * dz + dz * dx);
    }

    Vec3 centroid() const {
        return Vec3(
            0.5f * (bmin.x + bmax.x),
            0.5f * (bmin.y + bmax.y),
            0.5f * (bmin.z + bmax.z)
        );
    }
};
