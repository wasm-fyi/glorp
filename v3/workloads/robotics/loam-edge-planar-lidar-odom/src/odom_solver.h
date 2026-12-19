#ifndef ODOM_SOLVER_H
#define ODOM_SOLVER_H

#include "loam_types.h"
#include "kdtree64.h"

#define SUBMAP_HASH_SLOTS 8192
#define SUBMAP_MAX_PTS    4096

typedef struct {
    uint64_t key;
    float sx, sy, sz;
    uint32_t cnt;
    uint16_t ring;
    uint8_t used;
} SubmapVoxel;

typedef struct {
    SubmapVoxel *corner_tbl;
    SubmapVoxel *surf_tbl;
    LidarPoint *corner_pts;
    int32_t num_corner_pts;
    LidarPoint *surf_pts;
    int32_t num_surf_pts;
    float corner_leaf;
    float surf_leaf;
} LoamSubmap;

typedef struct {
    int32_t edge_corrs;
    int32_t surf_corrs;
    int32_t map_edge_corrs;
    int32_t map_surf_corrs;
    double mean_residual;
    int32_t degenerate_flags;
} OdomFrameStats;

void submap_init(LoamSubmap *m, float corner_leaf, float surf_leaf);
void submap_free(LoamSubmap *m);
void submap_insert_features(LoamSubmap *m, const SE3Pose *pose_world,
                            const LoamFeatures *feats);
void submap_materialize(LoamSubmap *m);

/* Scan-to-scan LOAM odometry (continuous-time deskewing + edge/planar LM) */
void loam_scan_to_scan_odom(const LoamFeatures *curr,
                             const LoamFeatures *prev,
                             const KDTree64 *prev_corner_kd,
                             const KDTree64 *prev_surf_kd,
                             SE3Pose *rel_pose_io,
                             OdomFrameStats *stats);

/* Scan-to-map refinement (5-NN PCA edge line + 5-NN plane patch fit + LM) */
void loam_scan_to_map_refine(const LoamFeatures *curr,
                             const LoamSubmap *map,
                             const KDTree64 *map_corner_kd,
                             const KDTree64 *map_surf_kd,
                             SE3Pose *world_pose_io,
                             OdomFrameStats *stats);

#endif /* ODOM_SOLVER_H */
