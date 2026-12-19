#ifndef OCTOMAP_HPP
#define OCTOMAP_HPP

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

constexpr int32_t OCTREE_DEPTH = 6; /* 64 x 64 x 64 grid */
constexpr int32_t GRID_RES     = (1 << OCTREE_DEPTH);
constexpr double  VOXEL_SIZE   = 0.125; /* 8.0m x 8.0m x 8.0m volume */

struct Vec3f {
    float x, y, z;
};

struct RayHit {
    Vec3f origin;
    Vec3f hit;
    int32_t valid_hit;
};

struct VoxelUpdate {
    uint16_t ix, iy, iz;
    uint8_t  is_hit;
    uint8_t  pad;
};

struct OctoStats {
    int64_t node_count;
    int64_t pruned_count;
    int64_t occupied_leaves;
    int64_t free_leaves;
    int64_t total_updates;
    int64_t ray_count;
    uint64_t tree_checksum;
};

/* WasmGC pruned 8-child octree exports (src/gc_octomap.wat) */
extern "C" {
    void    gc_octo_init(int32_t max_depth, float l_min, float l_max, float l_hit, float l_miss);
    void    gc_octo_insert_batch(const VoxelUpdate *updates, int32_t count);
    int32_t gc_octo_prune_pass(void);
    int32_t gc_octo_query_voxel(int32_t ix, int32_t iy, int32_t iz, float *out_logodds);
    uint64_t gc_octo_stats_and_hash(int32_t *out_nodes, int32_t *out_occ, int32_t *out_free);
}

/* Memory64 raycaster & DDA voxel traversal */
int32_t raycast_synthetic_scan(Vec3f sensor_pos, float yaw, int32_t num_az, int32_t num_el,
                               RayHit *out_rays);
int32_t dda_rasterize_rays(const RayHit *rays, int32_t num_rays, VoxelUpdate *out_updates,
                           int32_t max_updates);

#endif // OCTOMAP_HPP
