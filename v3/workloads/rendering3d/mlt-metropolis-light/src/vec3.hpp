#pragma once

#include <math.h>
#include <stdint.h>
#include <wasm_simd128.h>

namespace mlt {

constexpr float kPi = 3.14159265358979323846f;
constexpr float kInvPi = 1.0f / kPi;

struct Vec3 {
    float x, y, z;

    constexpr Vec3() : x(0.0f), y(0.0f), z(0.0f) {}
    constexpr Vec3(float x_, float y_, float z_) : x(x_), y(y_), z(z_) {}
    static constexpr Vec3 splat(float v) { return Vec3(v, v, v); }

    inline Vec3 operator+(const Vec3& o) const { return Vec3(x + o.x, y + o.y, z + o.z); }
    inline Vec3 operator-(const Vec3& o) const { return Vec3(x - o.x, y - o.y, z - o.z); }
    inline Vec3 operator*(const Vec3& o) const { return Vec3(x * o.x, y * o.y, z * o.z); }
    inline Vec3 operator*(float s) const { return Vec3(x * s, y * s, z * s); }
    inline Vec3 operator-() const { return Vec3(-x, -y, -z); }

    inline float dot(const Vec3& o) const { return x * o.x + y * o.y + z * o.z; }
    inline Vec3 cross(const Vec3& o) const {
        return Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);
    }
    inline float len_sq() const { return dot(*this); }
    inline float len() const { return sqrtf(dot(*this)); }
    inline Vec3 normalized() const {
        float l = len();
        return (l > 1e-10f) ? (*this * (1.0f / l)) : Vec3(0.0f, 1.0f, 0.0f);
    }
    inline float max_comp() const {
        float m = x > y ? x : y;
        return m > z ? m : z;
    }
    inline float luminance() const {
        return 0.2126f * x + 0.7152f * y + 0.0722f * z;
    }
};

struct ONB {
    Vec3 t, b, n;

    static inline ONB from_normal(const Vec3& n_in) {
        Vec3 n = n_in.normalized();
        float s = (n.z >= 0.0f) ? 1.0f : -1.0f;
        float a = -1.0f / (s + n.z);
        float bv = n.x * n.y * a;
        Vec3 t(1.0f + s * n.x * n.x * a, s * bv, -s * n.x);
        Vec3 b(bv, s + n.y * n.y * a, -n.y);
        return {t, b, n};
    }

    inline Vec3 to_world(const Vec3& local) const {
        return t * local.x + b * local.y + n * local.z;
    }
};

struct Ray {
    Vec3 orig;
    Vec3 dir;
    Vec3 inv_dir;

    static inline Ray make(const Vec3& o, const Vec3& d) {
        Vec3 dn = d.normalized();
        auto safe_inv = [](float v) {
            return (fabsf(v) > 1e-8f) ? (1.0f / v) : (v >= 0.0f ? 1e8f : -1e8f);
        };
        return {o, dn, Vec3(safe_inv(dn.x), safe_inv(dn.y), safe_inv(dn.z))};
    }
};

struct Rng {
    uint64_t state;
    Rng() : state(0) {}
    explicit Rng(uint64_t seed) : state(seed ^ 0x9E3779B97F4A7C15ULL) {}

    inline uint64_t next_u64() {
        state += 0x9E3779B97F4A7C15ULL;
        uint64_t z = state;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
        return z ^ (z >> 31);
    }

    inline float next_f32() {
        uint32_t u = (uint32_t)(next_u64() >> 40);
        return (float)u * (1.0f / 16777216.0f);
    }
};

inline float maxf(float a, float b) { return a > b ? a : b; }
inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

// Deterministic relaxed-SIMD 4-AABB slab test (no NaNs or -0.0 masks)
inline uint32_t intersect_4boxes_relaxed(
    const Ray& r,
    float tmax_in,
    v128_t minx, v128_t miny, v128_t minz,
    v128_t maxx, v128_t maxy, v128_t maxz,
    float t_out[4]
) {
    v128_t ox = wasm_f32x4_splat(r.orig.x);
    v128_t oy = wasm_f32x4_splat(r.orig.y);
    v128_t oz = wasm_f32x4_splat(r.orig.z);
    v128_t ix = wasm_f32x4_splat(r.inv_dir.x);
    v128_t iy = wasm_f32x4_splat(r.inv_dir.y);
    v128_t iz = wasm_f32x4_splat(r.inv_dir.z);

    v128_t t0x = wasm_f32x4_mul(wasm_f32x4_sub(minx, ox), ix);
    v128_t t1x = wasm_f32x4_mul(wasm_f32x4_sub(maxx, ox), ix);
    v128_t t0y = wasm_f32x4_mul(wasm_f32x4_sub(miny, oy), iy);
    v128_t t1y = wasm_f32x4_mul(wasm_f32x4_sub(maxy, oy), iy);
    v128_t t0z = wasm_f32x4_mul(wasm_f32x4_sub(minz, oz), iz);
    v128_t t1z = wasm_f32x4_mul(wasm_f32x4_sub(maxz, oz), iz);

    v128_t n_x = wasm_f32x4_relaxed_min(t0x, t1x);
    v128_t f_x = wasm_f32x4_relaxed_max(t0x, t1x);
    v128_t n_y = wasm_f32x4_relaxed_min(t0y, t1y);
    v128_t f_y = wasm_f32x4_relaxed_max(t0y, t1y);
    v128_t n_z = wasm_f32x4_relaxed_min(t0z, t1z);
    v128_t f_z = wasm_f32x4_relaxed_max(t0z, t1z);

    v128_t tnear = wasm_f32x4_relaxed_max(
        wasm_f32x4_splat(1e-4f),
        wasm_f32x4_relaxed_max(n_x, wasm_f32x4_relaxed_max(n_y, n_z))
    );
    v128_t tfar = wasm_f32x4_relaxed_min(
        wasm_f32x4_splat(tmax_in),
        wasm_f32x4_relaxed_min(f_x, wasm_f32x4_relaxed_min(f_y, f_z))
    );

    v128_t hit = wasm_f32x4_le(tnear, tfar);
    wasm_v128_store(t_out, tnear);
    return (uint32_t)wasm_i32x4_bitmask(hit);
}

} // namespace mlt
