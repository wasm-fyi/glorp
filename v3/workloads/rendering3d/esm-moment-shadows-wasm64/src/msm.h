#ifndef MSM_H
#define MSM_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

#define SM_SIZE 128
#define VIEW_W 96
#define VIEW_H 96

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    float b[4]; // (z, z^2, z^3, z^4)
} Moment4;

typedef struct {
    Vec3 light_pos;
    Vec3 light_dir;
    Vec3 light_right;
    Vec3 light_up;
    float ortho_half;
    float z_near;
    float z_far;
    Moment4 *mip0; // 128x128
    Moment4 *mip1; // 64x64
    Moment4 *mip2; // 32x32
} MomentShadowMap;

typedef struct {
    uint8_t *rgb;
    uint32_t umbra_pixels;
    uint32_t penumbra_pixels;
    uint32_t lit_pixels;
    double shadow_sum;
} MsmRenderResult;

static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline float fminf_s(float a, float b) { return a < b ? a : b; }
static inline float fmaxf_s(float a, float b) { return a > b ? a : b; }

static inline float dot3(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline Vec3 add3(Vec3 a, Vec3 b) {
    return (Vec3){a.x + b.x, a.y + b.y, a.z + b.z};
}

static inline Vec3 sub3(Vec3 a, Vec3 b) {
    return (Vec3){a.x - b.x, a.y - b.y, a.z - b.z};
}

static inline Vec3 mul3(Vec3 a, float s) {
    return (Vec3){a.x * s, a.y * s, a.z * s};
}

static inline Vec3 cross3(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static inline Vec3 norm3(Vec3 v) {
    float l2 = dot3(v, v);
    if (l2 < 1e-12f) return (Vec3){0.0f, 1.0f, 0.0f};
    float inv = 1.0f / sqrtf(l2);
    return mul3(v, inv);
}

float scene_depth_at_ray(Vec3 ro, Vec3 rd, Vec3 *out_pos, Vec3 *out_norm, Vec3 *out_albedo);
MomentShadowMap build_and_filter_msm(void);
float hamburger_4moment_shadow(Moment4 moments, float z_frag);
Moment4 sample_msm_trilinear(const MomentShadowMap *msm, float u, float v, float mip_lod);
MsmRenderResult render_msm_scene(const MomentShadowMap *msm);

#endif
