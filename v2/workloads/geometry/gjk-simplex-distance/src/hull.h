#ifndef HULL_H
#define HULL_H

#include "vec_simd.h"
#include <stdint.h>

typedef struct {
    int32_t n_verts;
    v128_t *verts;      /* local-space vertices */
    int32_t *adj_off;   /* CSR adjacency offsets, length n_verts + 1 */
    int32_t *adj_idx;   /* CSR neighbor vertex indices for hill climbing */
    v128_t rot_rows[3]; /* 3x3 world rotation rows */
    v128_t pos;         /* world translation */
    int32_t cache_idx;  /* warm-start support vertex cache */
} ConvexHull;

ConvexHull *hull_make_sphere_poly(int32_t n_verts, float rx, float ry, float rz, uint64_t seed);
ConvexHull *hull_make_prism(int32_t sides, float r, float half_h, uint64_t seed);
void hull_set_pose(ConvexHull *h, float yaw, float pitch, float roll, float tx, float ty, float tz);
v128_t hull_support_cached(ConvexHull *h, v128_t world_dir, int32_t *out_idx);
v128_t hull_support_exact(const ConvexHull *h, v128_t world_dir, int32_t *out_idx);

#endif /* HULL_H */
