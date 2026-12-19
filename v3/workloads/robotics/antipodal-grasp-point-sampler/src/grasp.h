#ifndef GRASP_H
#define GRASP_H

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    Vec3 pos;
    Vec3 normal;
} CloudPoint;

typedef struct {
    Vec3 bmin;
    Vec3 bmax;
    int32_t left;
    int32_t right;
    uint32_t start;
    uint32_t count;
} BvhNode;

typedef struct {
    CloudPoint *pts;
    uint32_t *indices;
    uint32_t count;
    BvhNode *nodes;
    uint32_t node_count;
} PointCloudBvh;

typedef struct {
    Vec3 center;
    Vec3 axis;
    Vec3 approach;
    float width;
    float score;
} GraspPose;

typedef struct {
    uint32_t valid_count;
    uint32_t rej_thickness;
    uint32_t rej_friction;
    uint32_t rej_collision;
    uint32_t rej_no_exit;
    float best_score;
    uint64_t top_hash;
} GraspSampleStats;

/* Imported from grasp_exn_ref.wat */
float grasp_validate_guarded(float width, float min_w, float max_w,
                             float c1, float c2, float cos_mu,
                             int32_t collides, int32_t cand_id, int32_t mode,
                             int32_t *out_status);

void synthesize_object_cloud(uint32_t obj_id, PointCloudBvh *bvh);
void estimate_cloud_normals(PointCloudBvh *bvh);
void build_point_bvh(PointCloudBvh *bvh);
int bvh_raycast_exit(const PointCloudBvh *bvh, Vec3 orig, Vec3 dir, uint32_t ignore_pt,
                     float max_dist, uint32_t *out_pt_idx, float *out_dist);
int bvh_check_box_collision(const PointCloudBvh *bvh, Vec3 bmin, Vec3 bmax, uint32_t skip_a, uint32_t skip_b);
GraspSampleStats sample_antipodal_grasps(const PointCloudBvh *bvh, uint32_t obj_id);

#endif
