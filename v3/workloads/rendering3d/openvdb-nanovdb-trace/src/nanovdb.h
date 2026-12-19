#ifndef NANOVDB_H
#define NANOVDB_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

// NanoVDB 5-4-3 Hierarchy:
//   LeafNode:  LOG2=3 (8^3 = 512 voxels)
//   LowerNode: LOG2=4 (16^3 = 4096 children -> 128^3 voxels)
//   UpperNode: LOG2=5 (32^3 = 32768 children -> 4096^3 voxels)
#define LEAF_LOG2  3
#define LOWER_LOG2 4
#define UPPER_LOG2 5

#define LEAF_DIM   8
#define LOWER_DIM  16
#define UPPER_DIM  32

#define LEAF_VOXELS  512
#define LOWER_SLOTS  4096
#define UPPER_SLOTS  32768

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

typedef struct {
    uint64_t value_mask[8]; // 512 bits
    float density[LEAF_VOXELS];
    float temp[LEAF_VOXELS];
    float max_density;
    int32_t origin[3];
} NanoLeaf;

typedef struct {
    uint64_t child_mask[64]; // 4096 bits
    int32_t child_idx[LOWER_SLOTS];
    int32_t origin[3];
} NanoLower;

typedef struct {
    uint64_t child_mask[512]; // 32768 bits
    // Compact open-address hash table mapping 15-bit local offset -> lower pool index
    int32_t ht_keys[512];
    int32_t ht_vals[512];
    int32_t origin[3];
} NanoUpper;

typedef struct {
    int32_t rx, ry, rz;
    int32_t upper_idx;
} RootEntry;

typedef struct {
    NanoLeaf* leaves;
    uint32_t leaf_count;
    uint32_t leaf_cap;

    NanoLower* lowers;
    uint32_t lower_count;
    uint32_t lower_cap;

    NanoUpper* uppers;
    uint32_t upper_count;
    uint32_t upper_cap;

    RootEntry root_entries[32];
    uint32_t root_count;

    int32_t bbox_min[3];
    int32_t bbox_max[3];
} NanoGrid;

typedef struct {
    uint64_t rays_cast;
    uint64_t hdda_steps;
    uint64_t upper_skips;
    uint64_t lower_skips;
    uint64_t leaf_skips;
    uint64_t voxel_evals;
    uint64_t shadow_rays;
} TraceStats;

// Grid building & sparse 5-4-3 lookup
void nanogrid_init(NanoGrid* g);
void nanogrid_populate_plume(NanoGrid* g);
int32_t nanogrid_probe(const NanoGrid* g, int32_t ix, int32_t iy, int32_t iz, int32_t* out_dim, float* out_dens, float* out_temp);

// Hierarchical DDA traversal
void hdda_trace_ray(const NanoGrid* g, Vec3 orig, Vec3 dir, Vec3 light_dir, Vec3* out_rgb, float* out_trans, TraceStats* stats);

// Full volume renderer
void render_nanovdb_view(const NanoGrid* g, int w, int h, Vec3 eye, Vec3 target, uint8_t* rgba_out, TraceStats* stats);

#endif
