#pragma once

#include <stdint.h>
#include <stddef.h>
#include <math.h>

namespace bvh8 {

struct Vec3 {
    float x, y, z;

    inline Vec3() : x(0.0f), y(0.0f), z(0.0f) {}
    inline Vec3(float x_, float y_, float z_) : x(x_), y(y_), z(z_) {}
    inline explicit Vec3(float s) : x(s), y(s), z(s) {}

    inline Vec3 operator+(const Vec3& o) const { return {x + o.x, y + o.y, z + o.z}; }
    inline Vec3 operator-(const Vec3& o) const { return {x - o.x, y - o.y, z - o.z}; }
    inline Vec3 operator*(const Vec3& o) const { return {x * o.x, y * o.y, z * o.z}; }
    inline Vec3 operator*(float s) const { return {x * s, y * s, z * s}; }
    inline Vec3 operator/(float s) const {
        float inv = 1.0f / s;
        return {x * inv, y * inv, z * inv};
    }
    inline Vec3 operator-() const { return {-x, -y, -z}; }
    inline Vec3& operator+=(const Vec3& o) { x += o.x; y += o.y; z += o.z; return *this; }
    inline Vec3& operator*=(float s) { x *= s; y *= s; z *= s; return *this; }

    inline float operator[](int i) const { return i == 0 ? x : (i == 1 ? y : z); }
    inline float& operator[](int i) { return i == 0 ? x : (i == 1 ? y : z); }
};

inline float dot(const Vec3& a, const Vec3& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline Vec3 cross(const Vec3& a, const Vec3& b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

inline float length_sq(const Vec3& v) { return dot(v, v); }
inline float length(const Vec3& v) { return sqrtf(dot(v, v)); }

inline Vec3 normalize(const Vec3& v) {
    float len = length(v);
    return len > 1e-12f ? v * (1.0f / len) : Vec3(0.0f, 1.0f, 0.0f);
}

inline float fmin_safe(float a, float b) { return a < b ? a : b; }
inline float fmax_safe(float a, float b) { return a > b ? a : b; }
inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

inline Vec3 vmin(const Vec3& a, const Vec3& b) {
    return {fmin_safe(a.x, b.x), fmin_safe(a.y, b.y), fmin_safe(a.z, b.z)};
}
inline Vec3 vmax(const Vec3& a, const Vec3& b) {
    return {fmax_safe(a.x, b.x), fmax_safe(a.y, b.y), fmax_safe(a.z, b.z)};
}

struct AABB {
    Vec3 lo;
    Vec3 hi;

    inline void reset() {
        lo = Vec3(1e30f, 1e30f, 1e30f);
        hi = Vec3(-1e30f, -1e30f, -1e30f);
    }
    inline void grow(const Vec3& p) {
        lo = vmin(lo, p);
        hi = vmax(hi, p);
    }
    inline void grow(const AABB& b) {
        lo = vmin(lo, b.lo);
        hi = vmax(hi, b.hi);
    }
    inline Vec3 extent() const { return hi - lo; }
    inline Vec3 centroid() const { return (lo + hi) * 0.5f; }
    inline float half_area() const {
        Vec3 e = extent();
        if (e.x < 0.0f || e.y < 0.0f || e.z < 0.0f) return 0.0f;
        return e.x * e.y + e.y * e.z + e.z * e.x;
    }
    inline float surface_area() const { return 2.0f * half_area(); }
};

struct Ray {
    Vec3 orig;
    Vec3 dir;
    Vec3 inv_dir;
    float tmin;
    float tmax;
    uint8_t octant; // bit 0: dx<0, bit 1: dy<0, bit 2: dz<0
};

inline float safe_rcp(float d) {
    const float eps = 1e-12f;
    if (d >= 0.0f && d < eps) return 1.0f / eps;
    if (d < 0.0f && d > -eps) return -1.0f / eps;
    return 1.0f / d;
}

inline Ray make_ray(const Vec3& o, const Vec3& d, float tmin = 1e-4f, float tmax = 1e20f) {
    Ray r;
    r.orig = o;
    r.dir = d;
    r.inv_dir = Vec3(safe_rcp(d.x), safe_rcp(d.y), safe_rcp(d.z));
    r.tmin = tmin;
    r.tmax = tmax;
    r.octant = (uint8_t)((d.x < 0.0f ? 1u : 0u) | (d.y < 0.0f ? 2u : 0u) | (d.z < 0.0f ? 4u : 0u));
    return r;
}

struct Rng {
    uint64_t state;
    explicit inline Rng(uint64_t seed) : state(seed) {}
    inline uint32_t next_u32() {
        uint64_t z = (state += 0x9e3779b97f4a7c15ULL);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
        return (uint32_t)((z ^ (z >> 31)) >> 32);
    }
    inline float next_f32() {
        return (float)(next_u32() >> 8) * (1.0f / 16777216.0f);
    }
};

inline Vec3 reflect(const Vec3& v, const Vec3& n) {
    return v - n * (2.0f * dot(v, n));
}

inline void build_onb(const Vec3& n, Vec3& t, Vec3& b) {
    if (fabsf(n.x) > 0.9f) {
        t = normalize(cross(Vec3(0.0f, 1.0f, 0.0f), n));
    } else {
        t = normalize(cross(Vec3(1.0f, 0.0f, 0.0f), n));
    }
    b = cross(n, t);
}

inline Vec3 cosine_hemisphere(float u1, float u2, const Vec3& n) {
    float r = sqrtf(fmax_safe(0.0f, u1));
    float phi = 6.28318530718f * u2;
    float x = r * cosf(phi);
    float y = r * sinf(phi);
    float z = sqrtf(fmax_safe(0.0f, 1.0f - u1));
    Vec3 t, b;
    build_onb(n, t, b);
    return normalize(t * x + b * y + n * z);
}

} // namespace bvh8
