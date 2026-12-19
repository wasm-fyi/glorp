#ifndef POTREE_H
#define POTREE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

#define LIKELY(x)   __builtin_expect(!!(x), 1)
#define UNLIKELY(x) __builtin_expect(!!(x), 0)

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    float m[16];
} Mat4;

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
    if (LIKELY(l2 > 1e-12f)) return vscale(a, 1.0f / sqrtf(l2));
    return v3(0.0f, 1.0f, 0.0f);
}
static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

typedef struct {
    float x, y, z;
    uint8_t r, g, b, intensity;
} LidarPoint;

typedef struct {
    Vec3 bmin;
    Vec3 bmax;
    float spacing;
    uint32_t point_start;
    uint32_t point_count;
    int32_t children[8];
    uint8_t level;
    uint8_t is_leaf;
} OctreeNode;

typedef struct {
    LidarPoint* raw_points;
    uint32_t raw_count;

    LidarPoint* lod_points; // packed points across LOD nodes in memory64
    uint32_t lod_point_count;

    OctreeNode* nodes;
    uint32_t node_count;
    uint32_t node_cap;
    int32_t root_idx;
} PotreeCloud;

typedef struct {
    float planes[6][4]; // ax + by + cz + d >= 0 inside
} Frustum;

typedef struct {
    uint64_t nodes_visited;
    uint64_t nodes_frustum_culled;
    uint64_t nodes_lod_pruned;
    uint64_t points_splatted;
    uint64_t pixels_edl_shaded;
} PotreeStats;

// Octree builder
void potree_build_lidar_cloud(PotreeCloud* cloud);

// Camera & frustum culling + LOD point splatting
Mat4 mat4_mul(Mat4 a, Mat4 b);
Mat4 mat4_look_at(Vec3 eye, Vec3 target, Vec3 up);
Mat4 mat4_perspective(float fovy_rad, float aspect, float znear, float zfar);
Frustum frustum_from_vp(Mat4 vp);

void potree_render_lod_splats(
    const PotreeCloud* cloud,
    Mat4 vp,
    Vec3 eye,
    int w, int h,
    float* depth_buf,
    uint8_t* rgb_buf,
    PotreeStats* stats
);

// Eye-Dome Lighting (EDL) depth-neighbor shader
void apply_eye_dome_lighting(
    int w, int h,
    const float* depth_buf,
    const uint8_t* rgb_in,
    uint8_t* rgba_out,
    float edl_strength,
    float edl_radius,
    PotreeStats* stats
);

#endif
