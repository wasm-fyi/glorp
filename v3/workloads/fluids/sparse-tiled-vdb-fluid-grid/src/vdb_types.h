#ifndef VDB_TYPES_H
#define VDB_TYPES_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include "glorp_shim.h"

/* OpenVDB 5-4-3 hierarchy parameters:
 *   Leaf3:     8x8x8 voxels    (log2 = 3, 512 voxels, 8 x u64 bitmask)
 *   Internal4: 16x16x16 leaves (log2 = 4, 4096 leaves, 64 x u64 bitmask)
 *   Internal5: 32x32x32 node4s (log2 = 5, 32768 node4s, 512 x u64 bitmask)
 *   Virtual domain: 4096 x 4096 x 4096 voxels = 68.7 billion virtual voxels!
 */
#define VDB_LEAF_DIM   8u
#define VDB_LEAF_SHIFT 3u
#define VDB_LEAF_MASK  7u
#define VDB_LEAF_SIZE  512u /* 8 * 8 * 8 */

#define VDB_MAX_BRICKS 384u

/* Virtual open-world origin of the smoke plume emitter (in brick coords 0..511) */
#define PLUME_ORIGIN_BX 256
#define PLUME_ORIGIN_BY 250
#define PLUME_ORIGIN_BZ 256

static inline float vdb_clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}
static inline float vdb_minf(float a, float b) { return a < b ? a : b; }
static inline float vdb_maxf(float a, float b) { return a > b ? a : b; }

static inline uint32_t voxel_idx(uint32_t lx, uint32_t ly, uint32_t lz) {
    return (lz << 6) | (ly << 3) | lx;
}

/* 8x8x8 sparse fluid brick residing in memory64 linear pool */
typedef struct VdbBrick {
    int32_t bx, by, bz;             /* Brick coordinate in [0..511]^3 (voxel = brick * 8) */
    int32_t nbr[6];                 /* Cached 6 face-neighbor brick indices (-x,+x,-y,+y,-z,+z), -1 if empty air */
    uint64_t active_mask[8];        /* 512-bit active voxel bitmask */
    uint32_t active_count;
    uint32_t flags;

    /* Primary fluid fields (512 floats each, 16-byte aligned for relaxed SIMD) */
    _Alignas(16) float density[VDB_LEAF_SIZE];
    _Alignas(16) float temp[VDB_LEAF_SIZE];
    _Alignas(16) float u[VDB_LEAF_SIZE];
    _Alignas(16) float v[VDB_LEAF_SIZE];
    _Alignas(16) float w[VDB_LEAF_SIZE];

    /* MacCormack predictor/corrector & vorticity scratch */
    _Alignas(16) float phi_hat[VDB_LEAF_SIZE];
    _Alignas(16) float phi_hat2[VDB_LEAF_SIZE];
    _Alignas(16) float u_next[VDB_LEAF_SIZE];
    _Alignas(16) float v_next[VDB_LEAF_SIZE];
    _Alignas(16) float w_next[VDB_LEAF_SIZE];
    _Alignas(16) float omega_x[VDB_LEAF_SIZE];
    _Alignas(16) float omega_y[VDB_LEAF_SIZE];
    _Alignas(16) float omega_z[VDB_LEAF_SIZE];
    _Alignas(16) float omega_mag[VDB_LEAF_SIZE];

    /* Sparse Poisson pressure PCG workspace */
    _Alignas(16) float div[VDB_LEAF_SIZE];
    _Alignas(16) float p[VDB_LEAF_SIZE];
    _Alignas(16) float r[VDB_LEAF_SIZE];
    _Alignas(16) float d[VDB_LEAF_SIZE];
    _Alignas(16) float ad[VDB_LEAF_SIZE];
} VdbBrick;

typedef struct VdbPool {
    VdbBrick* bricks;
    uint32_t brick_count;
    int32_t* coord_buf;             /* Packed (bx, by, bz) triples for GC batch neighbor resolve */
    int32_t* nbr_buf;               /* Returned 6-neighbor indices per brick */
    uint32_t total_dilations;
    uint32_t total_pruned;
    uint32_t total_pcg_iters;
} VdbPool;

/* Imported WasmGC 5-4-3 VDB Tree runtime (merged via wasm-merge, zero host imports) */
void gc_vdb_reset(void)
    __attribute__((import_module("gc_vdb"), import_name("vdb_reset")));

int32_t gc_vdb_insert_leaf(int32_t bx, int32_t by, int32_t bz, int32_t brick_idx, const uint64_t* mask8)
    __attribute__((import_module("gc_vdb"), import_name("vdb_insert_leaf")));

int32_t gc_vdb_lookup_brick(int32_t bx, int32_t by, int32_t bz)
    __attribute__((import_module("gc_vdb"), import_name("vdb_lookup_brick")));

int32_t gc_vdb_resolve_neighbors(const int32_t* coords_xyz, uint32_t count, int32_t* out_nbrs6)
    __attribute__((import_module("gc_vdb"), import_name("vdb_resolve_neighbors")));

uint64_t gc_vdb_visit_and_hash(uint32_t seed)
    __attribute__((import_module("gc_vdb"), import_name("vdb_visit_and_hash")));

/* Pool & topology API (vdb_pool.c) */
void vdb_pool_init(VdbPool* pool);
int32_t vdb_pool_get_or_alloc(VdbPool* pool, int32_t bx, int32_t by, int32_t bz);
void vdb_pool_sync_neighbors(VdbPool* pool);
void vdb_pool_emit_smoke_plume(VdbPool* pool, uint32_t step);
void vdb_pool_dilate_topology(VdbPool* pool);
void vdb_pool_prune_empty_bricks(VdbPool* pool);
void vdb_brick_update_bitmask(VdbBrick* b);

/* Advection, buoyancy & vorticity confinement API (vdb_advect.c) */
void vdb_advect_maccormack(VdbPool* pool, float dt);
void vdb_apply_buoyancy_and_vorticity(VdbPool* pool, float dt);

/* Sparse Poisson pressure solver API (vdb_pressure.c) */
uint32_t vdb_project_pressure_pcg(VdbPool* pool, uint32_t max_iters, float tol);

#endif /* VDB_TYPES_H */
