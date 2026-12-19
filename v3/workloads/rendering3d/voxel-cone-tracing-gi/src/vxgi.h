#ifndef VXGI_H
#define VXGI_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

/* -------------------------------------------------------------------------
 * Crassin Voxel Cone Tracing (VXGI) 3D Anisotropic Clipmap GI Engine
 * ------------------------------------------------------------------------- */

#define VXGI_CLIP_LEVELS 3
#define VXGI_BASE_RES    24
#define VXGI_MIP1_RES    12
#define VXGI_MIP2_RES    6
#define VXGI_MIP3_RES    3
#define VXGI_FACES       6

/* Render resolution (64x48 across 2 dynamic camera/light keyframes) */
#define VXGI_WIDTH       64
#define VXGI_HEIGHT      48
#define VXGI_PIXELS      (VXGI_WIDTH * VXGI_HEIGHT)

#define VXGI_MAX_TRIS    256
#define VXGI_MAX_MATS    16
#define VXGI_MAX_LIGHTS  4

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    float r, g, b, a;
} Vec4;

typedef struct {
    Vec3 mn;
    Vec3 mx;
} AABB;

typedef struct {
    Vec3 albedo;
    Vec3 emissive;
    float roughness;
    float metallic;
    float noise_scale;
    float noise_strength;
    int32_t noise_seed;
} Material;

typedef struct {
    Vec3 v0, v1, v2;
    Vec3 normal;
    AABB bounds;
    Vec3 centroid;
    int32_t mat_id;
} Triangle;

typedef struct {
    AABB bounds;
    int32_t left;
    int32_t right;
    int32_t first_tri;
    int32_t tri_count;
} BVHNode;

typedef struct {
    Vec3 pos;
    Vec3 color;
    float intensity;
    float radius;
} AreaLight;

typedef struct {
    Vec3 pos;
    Vec3 normal;
    Vec3 albedo;
    Vec3 emissive;
    float roughness;
    float metallic;
    float depth;
    uint8_t valid;
} GBufferPixel;

typedef struct {
    Vec3 center;
    float half_extent;
    float voxel_size;
    /* Base isotropic voxel grid: [z][y][x] */
    Vec4 *base;
    float *base_weight;
    /* Anisotropic 6-face mipmaps: [face][z][y][x]
     * Faces: 0=+X, 1=-X, 2=+Y, 3=-Y, 4=+Z, 5=-Z */
    Vec4 *mip1[VXGI_FACES];
    Vec4 *mip2[VXGI_FACES];
    Vec4 *mip3[VXGI_FACES];
} ClipmapLevel;

typedef struct {
    ClipmapLevel levels[VXGI_CLIP_LEVELS];
} VXGIClipmap;

typedef struct {
    Triangle tris[VXGI_MAX_TRIS];
    int32_t tri_count;
    int32_t tri_indices[VXGI_MAX_TRIS];
    BVHNode bvh[VXGI_MAX_TRIS * 2];
    int32_t bvh_count;
    Material mats[VXGI_MAX_MATS];
    int32_t mat_count;
    AreaLight lights[VXGI_MAX_LIGHTS];
    int32_t light_count;
} Scene;

typedef struct {
    float t;
    Vec3 pos;
    Vec3 normal;
    int32_t tri_idx;
    bool hit;
} RayHit;

/* Vector math helpers */
static inline Vec3 v3(float x, float y, float z) {
    Vec3 r = {x, y, z};
    return r;
}

static inline Vec3 v3_add(Vec3 a, Vec3 b) {
    return v3(a.x + b.x, a.y + b.y, a.z + b.z);
}

static inline Vec3 v3_sub(Vec3 a, Vec3 b) {
    return v3(a.x - b.x, a.y - b.y, a.z - b.z);
}

static inline Vec3 v3_mul(Vec3 a, Vec3 b) {
    return v3(a.x * b.x, a.y * b.y, a.z * b.z);
}

static inline Vec3 v3_scale(Vec3 a, float s) {
    return v3(a.x * s, a.y * s, a.z * s);
}

static inline float v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return v3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

static inline float v3_len(Vec3 a) {
    return sqrtf(v3_dot(a, a));
}

static inline Vec3 v3_norm(Vec3 a) {
    float len = v3_len(a);
    if (len < 1e-7f) return v3(0.0f, 1.0f, 0.0f);
    float inv = 1.0f / len;
    return v3_scale(a, inv);
}

static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline v128_t v4_load(const Vec4 *p) {
    return wasm_v128_load(p);
}

static inline void v4_store(Vec4 *p, v128_t v) {
    wasm_v128_store(p, v);
}

/* Relaxed-SIMD front-to-back alpha compositing:
 * dst_out = front + (1 - front.a) * back */
static inline v128_t vxgi_over_relaxed(v128_t front, v128_t back) {
    v128_t alpha = wasm_i32x4_shuffle(front, front, 3, 3, 3, 3);
    v128_t one = wasm_f32x4_splat(1.0f);
    v128_t inv_a = wasm_f32x4_sub(one, alpha);
    inv_a = wasm_f32x4_relaxed_max(inv_a, wasm_f32x4_splat(0.0f));
    return wasm_f32x4_relaxed_madd(inv_a, back, front);
}

/* Relaxed-SIMD linear interpolation: a + t * (b - a) */
static inline v128_t vxgi_lerp_relaxed(v128_t a, v128_t b, float t) {
    v128_t vt = wasm_f32x4_splat(t);
    return wasm_f32x4_relaxed_madd(vt, wasm_f32x4_sub(b, a), a);
}

static inline int32_t vidx3(int32_t x, int32_t y, int32_t z, int32_t res) {
    return (z * res + y) * res + x;
}

/* Scene & BVH functions (src/scene.c) */
void scene_build(Scene *scene, int32_t frame_idx);
void scene_eval_material(const Material *m, Vec3 pos, Vec3 *out_albedo, float *out_roughness);
RayHit scene_intersect(const Scene *scene, Vec3 ro, Vec3 rd, float t_min, float t_max);
bool scene_occluded(const Scene *scene, Vec3 ro, Vec3 rd, float t_min, float t_max);
Vec3 scene_direct_lighting(const Scene *scene, Vec3 pos, Vec3 normal, Vec3 view_dir,
                           Vec3 albedo, float roughness, float metallic);
void scene_render_gbuffer(const Scene *scene, Vec3 cam_pos, Vec3 cam_target,
                          GBufferPixel *gbuf);

/* Voxelizer & Anisotropic Clipmap Pre-filter (src/voxelizer.c) */
bool clipmap_alloc(VXGIClipmap *cm);
void clipmap_voxelize_and_filter(VXGIClipmap *cm, const Scene *scene, Vec3 focus_center);
uint64_t clipmap_energy_digest(const VXGIClipmap *cm);

/* Cone Tracer & Shading (src/cone_trace.c) */
void vxgi_shade_frame(const Scene *scene, const VXGIClipmap *cm,
                      const GBufferPixel *gbuf, Vec3 cam_pos,
                      Vec3 *hdr_out, uint8_t *ldr_out);

#endif /* VXGI_H */
