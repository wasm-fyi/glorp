#ifndef BDPT_VEC3_H
#define BDPT_VEC3_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

#define BDPT_PI 3.14159265358979323846f
#define BDPT_INV_PI 0.31830988618379067154f
#define BDPT_TWO_PI 6.28318530717958647692f
#define BDPT_EPS 1.0e-4f

typedef struct __attribute__((aligned(16))) {
    float x, y, z, w;
} Vec3;

static inline Vec3 v3(float x, float y, float z) {
    Vec3 r = { x, y, z, 0.0f };
    return r;
}

static inline Vec3 v3_splat(float s) {
    Vec3 r = { s, s, s, 0.0f };
    return r;
}

static inline v128_t v3_load(Vec3 a) {
    return wasm_v128_load(&a);
}

static inline Vec3 v3_store(v128_t v) {
    Vec3 r;
    wasm_v128_store(&r, v);
    r.w = 0.0f;
    return r;
}

static inline Vec3 v3_add(Vec3 a, Vec3 b) {
    return v3_store(wasm_f32x4_add(v3_load(a), v3_load(b)));
}

static inline Vec3 v3_sub(Vec3 a, Vec3 b) {
    return v3_store(wasm_f32x4_sub(v3_load(a), v3_load(b)));
}

static inline Vec3 v3_mul(Vec3 a, Vec3 b) {
    return v3_store(wasm_f32x4_mul(v3_load(a), v3_load(b)));
}

static inline Vec3 v3_scale(Vec3 a, float s) {
    return v3_store(wasm_f32x4_mul(v3_load(a), wasm_f32x4_splat(s)));
}

static inline Vec3 v3_neg(Vec3 a) {
    return v3(-a.x, -a.y, -a.z);
}

/* Relaxed-SIMD FMA: a * b + c (hardware FMA in Wasm 3.0) */
static inline Vec3 v3_madd(Vec3 a, Vec3 b, Vec3 c) {
    return v3_store(wasm_f32x4_relaxed_madd(v3_load(a), v3_load(b), v3_load(c)));
}

/* Relaxed-SIMD FMA with scalar multiplier: a * s + c */
static inline Vec3 v3_smadd(Vec3 a, float s, Vec3 c) {
    return v3_store(wasm_f32x4_relaxed_madd(v3_load(a), wasm_f32x4_splat(s), v3_load(c)));
}

/* Relaxed-SIMD FNMA: c - a * b */
static inline Vec3 v3_nmadd(Vec3 a, Vec3 b, Vec3 c) {
    return v3_store(wasm_f32x4_relaxed_nmadd(v3_load(a), v3_load(b), v3_load(c)));
}

static inline float v3_dot(Vec3 a, Vec3 b) {
    v128_t p = wasm_f32x4_mul(v3_load(a), v3_load(b));
    return wasm_f32x4_extract_lane(p, 0) +
           wasm_f32x4_extract_lane(p, 1) +
           wasm_f32x4_extract_lane(p, 2);
}

static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return v3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

static inline float v3_len2(Vec3 a) {
    return v3_dot(a, a);
}

static inline float v3_len(Vec3 a) {
    return __builtin_sqrtf(v3_len2(a));
}

static inline Vec3 v3_norm(Vec3 a) {
    float l2 = v3_len2(a);
    if (l2 <= 1.0e-20f) return v3(0.0f, 1.0f, 0.0f);
    return v3_scale(a, 1.0f / __builtin_sqrtf(l2));
}

static inline bool v3_is_black(Vec3 c) {
    return (c.x <= 1.0e-9f && c.y <= 1.0e-9f && c.z <= 1.0e-9f);
}

static inline float v3_max_comp(Vec3 c) {
    float m = c.x > c.y ? c.x : c.y;
    return m > c.z ? m : c.z;
}

static inline float v3_luminance(Vec3 c) {
    return 0.2126f * c.x + 0.7152f * c.y + 0.0722f * c.z;
}

static inline Vec3 v3_min(Vec3 a, Vec3 b) {
    return v3_store(wasm_f32x4_min(v3_load(a), v3_load(b)));
}

static inline Vec3 v3_max(Vec3 a, Vec3 b) {
    return v3_store(wasm_f32x4_max(v3_load(a), v3_load(b)));
}

static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline float absf(float x) {
    return x < 0.0f ? -x : x;
}

/* Duff et al. (2017) branchless orthonormal basis from unit normal n */
static inline void build_onb(Vec3 n, Vec3 *t_out, Vec3 *b_out) {
    float sign = (n.z >= 0.0f) ? 1.0f : -1.0f;
    float a = -1.0f / (sign + n.z);
    float b = n.x * n.y * a;
    *t_out = v3(1.0f + sign * n.x * n.x * a, sign * b, -sign * n.x);
    *b_out = v3(b, sign + n.y * n.y * a, -n.y);
}

static inline Vec3 local_to_world(Vec3 local, Vec3 t, Vec3 b, Vec3 n) {
    Vec3 r = v3_scale(t, local.x);
    r = v3_smadd(b, local.y, r);
    r = v3_smadd(n, local.z, r);
    return r;
}

/* Deterministic PCG32 PRNG */
typedef struct {
    uint64_t state;
    uint64_t inc;
} Rng;

static inline uint32_t rng_u32(Rng *r) {
    uint64_t oldstate = r->state;
    r->state = oldstate * 6364136223846793005ULL + (r->inc | 1ULL);
    uint32_t xorshifted = (uint32_t)(((oldstate >> 18u) ^ oldstate) >> 27u);
    uint32_t rot = (uint32_t)(oldstate >> 59u);
    return (xorshifted >> rot) | (xorshifted << ((-rot) & 31u));
}

static inline void rng_init(Rng *r, uint64_t seed, uint64_t seq) {
    r->state = 0ULL;
    r->inc = (seq << 1u) | 1ULL;
    rng_u32(r);
    r->state += seed;
    rng_u32(r);
}

static inline float rng_f32(Rng *r) {
    return (float)(rng_u32(r) >> 8u) * (1.0f / 16777216.0f);
}

#endif /* BDPT_VEC3_H */
