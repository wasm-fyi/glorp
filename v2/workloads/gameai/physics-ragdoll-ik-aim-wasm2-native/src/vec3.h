#pragma once
#include <math.h>

typedef struct {
    float x;
    float y;
    float z;
} Vec3;

static inline Vec3 v3(float x, float y, float z) {
    return (Vec3){x, y, z};
}

static inline Vec3 v3_add(Vec3 a, Vec3 b) {
    return (Vec3){a.x + b.x, a.y + b.y, a.z + b.z};
}

static inline Vec3 v3_sub(Vec3 a, Vec3 b) {
    return (Vec3){a.x - b.x, a.y - b.y, a.z - b.z};
}

static inline Vec3 v3_scale(Vec3 a, float s) {
    return (Vec3){a.x * s, a.y * s, a.z * s};
}

static inline float v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static inline float v3_len_sq(Vec3 a) {
    return v3_dot(a, a);
}

static inline float v3_len(Vec3 a) {
    return sqrtf(v3_len_sq(a));
}

static inline Vec3 v3_norm(Vec3 a) {
    float l = v3_len(a);
    if (l < 1e-7f) return (Vec3){0.0f, 1.0f, 0.0f};
    float inv = 1.0f / l;
    return v3_scale(a, inv);
}

// Rotates vector `v` around unit axis `k` by angle whose cos/sin are given (Rodrigues formula).
static inline Vec3 v3_rotate_axis(Vec3 v, Vec3 k, float cos_a, float sin_a) {
    Vec3 kxv = v3_cross(k, v);
    float kdv = v3_dot(k, v);
    return (Vec3){
        v.x * cos_a + kxv.x * sin_a + k.x * kdv * (1.0f - cos_a),
        v.y * cos_a + kxv.y * sin_a + k.y * kdv * (1.0f - cos_a),
        v.z * cos_a + kxv.z * sin_a + k.z * kdv * (1.0f - cos_a)
    };
}

// Clamps unit direction `dir` into the angular cone centered on unit `ref_dir` with min cosine `min_cos`.
static inline Vec3 v3_clamp_cone(Vec3 dir, Vec3 ref_dir, float min_cos) {
    float d = v3_dot(dir, ref_dir);
    if (d >= min_cos) return dir;
    if (min_cos >= 0.9999f) return ref_dir;

    // Decompose `dir` onto `ref_dir` + perpendicular component.
    Vec3 perp = v3_sub(dir, v3_scale(ref_dir, d));
    float plen = v3_len(perp);
    if (plen < 1e-6f) {
        // Pick an arbitrary orthogonal vector if antiparallel
        Vec3 ortho = (fabsf(ref_dir.x) < 0.8f) ? v3(1.0f, 0.0f, 0.0f) : v3(0.0f, 1.0f, 0.0f);
        perp = v3_norm(v3_cross(ref_dir, ortho));
    } else {
        perp = v3_scale(perp, 1.0f / plen);
    }
    float sin_max = sqrtf((1.0f - min_cos * min_cos) > 0.0f ? (1.0f - min_cos * min_cos) : 0.0f);
    return v3_norm(v3_add(v3_scale(ref_dir, min_cos), v3_scale(perp, sin_max)));
}
