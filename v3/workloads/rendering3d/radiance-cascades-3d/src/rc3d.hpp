#pragma once
#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>

namespace rc3d {

struct Vec3 {
    float x, y, z;
};

static inline Vec3 v3(float x, float y, float z) { return {x, y, z}; }
static inline Vec3 vadd(Vec3 a, Vec3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 vsub(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 vmul(Vec3 a, Vec3 b) { return {a.x * b.x, a.y * b.y, a.z * b.z}; }
static inline Vec3 vscale(Vec3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
static inline float vdot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3 vcross(Vec3 a, Vec3 b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}
static inline Vec3 vnorm(Vec3 a) {
    float l2 = vdot(a, a);
    if (l2 > 1e-12f) {
        float inv = 1.0f / sqrtf(l2);
        return vscale(a, inv);
    }
    return {0.0f, 1.0f, 0.0f};
}
static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

struct Ray {
    Vec3 orig;
    Vec3 dir;
    Vec3 inv_dir;
};

static inline Ray make_ray(Vec3 o, Vec3 d) {
    return {
        o,
        d,
        {
            fabsf(d.x) > 1e-8f ? 1.0f / d.x : (d.x >= 0.0f ? 1e8f : -1e8f),
            fabsf(d.y) > 1e-8f ? 1.0f / d.y : (d.y >= 0.0f ? 1e8f : -1e8f),
            fabsf(d.z) > 1e-8f ? 1.0f / d.z : (d.z >= 0.0f ? 1e8f : -1e8f)
        }
    };
}

struct Sphere {
    Vec3 center;
    float radius;
    Vec3 albedo;
    Vec3 emission;
};

struct Box {
    Vec3 bmin;
    Vec3 bmax;
    Vec3 albedo;
    Vec3 emission;
};

struct TriMesh {
    Vec3* verts;
    uint32_t* indices;
    uint32_t vert_count;
    uint32_t tri_count;
    Vec3 bmin;
    Vec3 bmax;
    Vec3 albedo;
};

struct HitInfo {
    bool hit;
    float t;
    Vec3 pos;
    Vec3 normal;
    Vec3 albedo;
    Vec3 emission;
};

struct Scene {
    Sphere spheres[4];
    uint32_t num_spheres;
    Box boxes[8];
    uint32_t num_boxes;
    TriMesh hero_mesh;
    uint32_t mesh_clusters;
};

// 4-level 3D Radiance Cascade hierarchy
// Spatial dims halve per cascade: 16x10x16 -> 8x5x8 -> 4x3x4 -> 2x2x2
// Angular bins quadruple per cascade: 8 -> 32 -> 128 -> 512
static constexpr int NUM_CASCADES = 4;

struct CascadeLevel {
    int nx, ny, nz;
    int n_dirs;
    float t_min;
    float t_max;
    Vec3 origin;
    Vec3 cell_size;
    // Flat array of size (nx * ny * nz * n_dirs * 4): [r, g, b, beta]
    float* intervals;
};

struct CascadeSystem {
    CascadeLevel levels[NUM_CASCADES];
    Vec3* probe_irradiance; // collapsed level-0 diffuse irradiance (nx*ny*nz)
    uint64_t rays_traced;
    uint64_t merges_done;
    uint64_t mesh_hits;
};

void build_scene(Scene* scene);
HitInfo trace_scene(const Scene* scene, const Ray& ray, float t_min, float t_max, uint64_t* mesh_hits);

void init_cascades(CascadeSystem* sys);
Vec3 cascade_dir(int level, int dir_idx);
void trace_all_cascades(const Scene* scene, CascadeSystem* sys);
void merge_cascades_top_down(CascadeSystem* sys);
Vec3 sample_cascade0_irradiance(const CascadeSystem* sys, Vec3 world_pos, Vec3 normal);

void render_final_view(const Scene* scene, const CascadeSystem* sys, int w, int h, uint8_t* rgba_out, uint64_t* out_primary_hits);

} // namespace rc3d
