#ifndef RADIOSITY_HPP
#define RADIOSITY_HPP

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

static constexpr int HC_RES = 24;
static constexpr int HC_HALF = 12;
static constexpr int HC_PIXELS = HC_RES * HC_RES + 4 * HC_RES * HC_HALF; // 1728

struct Vec3 {
    float x, y, z;
};

static inline float fminf_local(float a, float b) { return a < b ? a : b; }
static inline float fmaxf_local(float a, float b) { return a > b ? a : b; }
static inline Vec3 v3(float x, float y, float z) { return {x, y, z}; }
static inline Vec3 v3_add(Vec3 a, Vec3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 v3_sub(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 v3_scale(Vec3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
static inline float v3_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
static inline float v3_len(Vec3 a) { return sqrtf(v3_dot(a, a)); }
static inline Vec3 v3_norm(Vec3 a) {
    float l = v3_len(a);
    return l > 1e-8f ? v3_scale(a, 1.0f / l) : v3(0.0f, 0.0f, 1.0f);
}

struct Patch {
    Vec3 v0, v1, v2;
    Vec3 center;
    Vec3 normal;
    float area;
    float albedo;     // diffuse reflectance rho = 1 - absorptivity
    float emissivity; // thermal emissivity eps
    float q_emit;     // internal radiative heat power / diffuse emission
    float rad_total;
    float rad_unshot;
    float temp_k;
};

struct RadiositySystem {
    int num_patches;
    Patch* patches;
    float* form_factors; // N x N dense patch form factor matrix F[i*N + j]
    float* hc_weights;   // HC_PIXELS delta form-factor table
};

extern "C" {
    void hc_v3_reset(void);
    void hc_zbuf_clear(void);
    void hc_zbuf_test_write(int32_t pix, float depth, int32_t patch_id);
    int32_t hc_zbuf_read_id(int32_t pix);
    float hc_guard_row_sum(float s);
    int32_t hc_clamped_rows(void);
}

void build_spacecraft_scene(RadiositySystem* sys);
void init_hemicube_weights(RadiositySystem* sys);
void compute_all_view_factors(RadiositySystem* sys);
void solve_progressive_radiosity(RadiositySystem* sys, int steps);
void solve_stefan_boltzmann_equilibrium(RadiositySystem* sys, int iters);

#endif
