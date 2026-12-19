#ifndef SPECTRAL_H
#define SPECTRAL_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

#define LAMBDA_MIN  380.0f
#define LAMBDA_MAX  740.0f
#define LAMBDA_SPAN 360.0f

typedef struct {
    float x, y, z;
} Vec3;

static inline Vec3 v3(float x, float y, float z) { Vec3 r = {x, y, z}; return r; }
static inline Vec3 vadd(Vec3 a, Vec3 b) { return v3(a.x + b.x, a.y + b.y, a.z + b.z); }
static inline Vec3 vsub(Vec3 a, Vec3 b) { return v3(a.x - b.x, a.y - b.y, a.z - b.z); }
static inline Vec3 vscale(Vec3 a, float s) { return v3(a.x * s, a.y * s, a.z * s); }
static inline float vdot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3 vcross(Vec3 a, Vec3 b) {
    return v3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
}
static inline Vec3 vnorm(Vec3 a) {
    float l2 = vdot(a, a);
    if (l2 > 1e-12f) return vscale(a, 1.0f / sqrtf(l2));
    return v3(0.0f, 1.0f, 0.0f);
}
static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

// 4-wavelength stratified packet packed in v128_t (lane 0 is Hero wavelength)
typedef struct {
    v128_t lambda;     // nm in [380, 740]
    v128_t throughput; // spectral path throughput
    v128_t radiance;   // accumulated spectral radiance
    uint8_t dispersed; // 1 after dispersive refraction (locks hero lane)
} HeroPacket;

typedef enum {
    MAT_DIFFUSE_WHITE = 0,
    MAT_DIFFUSE_RED,
    MAT_DIFFUSE_BLUE,
    MAT_DIFFUSE_GOLD,
    MAT_SELLMEIER_GLASS,
    MAT_THINFILM_METAL,
    MAT_FLUORESCENT,
    MAT_LIGHT_D65
} MaterialId;

typedef struct {
    Vec3 center;
    float radius;
    MaterialId mat;
} Sphere;

typedef struct {
    Vec3 bmin;
    Vec3 bmax;
    MaterialId mat;
} Box;

typedef struct {
    Vec3 v0, v1, v2;
    MaterialId mat;
} Triangle;

typedef struct {
    bool hit;
    float t;
    Vec3 pos;
    Vec3 normal;
    MaterialId mat;
} HitInfo;

typedef struct {
    Sphere spheres[4];
    int num_spheres;
    Box boxes[7];
    int num_boxes;
    Triangle prism_tris[8]; // Triangular glass prism
    int num_tris;
    Vec3 light_min;
    Vec3 light_max;
} SpectralScene;

typedef struct {
    uint64_t paths_traced;
    uint64_t dispersion_bounces;
    uint64_t thinfilm_bounces;
    uint64_t fluor_shifts;
    uint64_t total_bounces;
} SpectralStats;

// Spectral packet & CIE XYZ functions
HeroPacket hero_packet_init(float u0);
v128_t eval_d65_illuminant(v128_t lambda);
v128_t eval_material_reflectance(MaterialId mat, v128_t lambda);
void packet_to_xyz(v128_t lambda, v128_t rad, float* out_x, float* out_y, float* out_z);
Vec3 xyz_to_linear_srgb(float X, float Y, float Z);

// Physical materials: Sellmeier dispersion, Airy thin-film, Fluorescence
v128_t sellmeier_ior_sf11(v128_t lambda_nm);
float sellmeier_ior_scalar(float lambda_nm);
float fresnel_dielectric(float cos_i, float eta_i, float eta_t);
v128_t eval_airy_thinfilm(v128_t lambda_nm, float cos_theta, float film_nm, float n_film);
v128_t eval_fluorescence_rerad(v128_t lambda_nm, v128_t incoming_flux);

// Scene & MC path tracer
void spectral_scene_build(SpectralScene* s);
HitInfo spectral_scene_trace(const SpectralScene* s, Vec3 orig, Vec3 dir, float t_max);
void render_spectral_frame(const SpectralScene* s, int w, int h, int spp, uint8_t* rgba_out, Vec3* xyz_accum_out, SpectralStats* stats);

#endif
