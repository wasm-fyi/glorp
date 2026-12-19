#ifndef BDPT_BVH_H
#define BDPT_BVH_H

#include "scene.h"

typedef struct {
    Vec3 origin;
    Vec3 dir;
    Vec3 inv_dir;
    float t_min;
    float t_max;
} Ray;

typedef struct {
    float t;
    Vec3 pos;
    Vec3 ng; /* Geometric normal (oriented consistently with primitive) */
    Vec3 ns; /* Shading normal */
    int mat_id;
    int light_id;
    int prim_id;
    bool hit;
} HitInfo;

typedef struct {
    Vec3 bmin;
    Vec3 bmax;
} AABB;

#define MAX_BVH_NODES (MAX_PRIMS * 2)

typedef struct {
    AABB box;
    int left;
    int right;
    int start;
    int count;
} BVHNode;

typedef struct {
    BVHNode nodes[MAX_BVH_NODES];
    int prim_indices[MAX_PRIMS];
    int num_nodes;
} BVH;

static inline Ray ray_make(Vec3 origin, Vec3 dir, float t_min, float t_max) {
    Ray r;
    r.origin = origin;
    r.dir = dir;
    r.inv_dir = v3(
        absf(dir.x) > 1.0e-12f ? (1.0f / dir.x) : (dir.x >= 0.0f ? 1.0e12f : -1.0e12f),
        absf(dir.y) > 1.0e-12f ? (1.0f / dir.y) : (dir.y >= 0.0f ? 1.0e12f : -1.0e12f),
        absf(dir.z) > 1.0e-12f ? (1.0f / dir.z) : (dir.z >= 0.0f ? 1.0e12f : -1.0e12f)
    );
    r.t_min = t_min;
    r.t_max = t_max;
    return r;
}

void bvh_build(BVH *bvh, const Scene *scene);
bool bvh_intersect(const BVH *bvh, const Scene *scene, Ray ray, HitInfo *out_hit);
bool bvh_occluded(const BVH *bvh, const Scene *scene, Vec3 p_from, Vec3 p_to);

#endif /* BDPT_BVH_H */
