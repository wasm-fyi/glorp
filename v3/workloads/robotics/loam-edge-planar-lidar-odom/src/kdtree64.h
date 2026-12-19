#ifndef KDTREE64_H
#define KDTREE64_H

#include "loam_types.h"

#define KD_MAX_K 8

typedef struct {
    float x, y, z;
    float split_val;
    int64_t left;       /* 64-bit node index in memory64 arena (-1 = none) */
    int64_t right;
    int32_t pt_idx;     /* original index into point array */
    int32_t axis;       /* 0=x, 1=y, 2=z */
} KDNode64;

typedef struct {
    KDNode64 *nodes;
    const LidarPoint *pts;
    int64_t num_nodes;
    int64_t root;
} KDTree64;

typedef struct {
    int32_t idx[KD_MAX_K];
    float dist2[KD_MAX_K];
    int32_t count;
    int32_t max_k;
    float max_dist2;
} KDResult;

void kdtree64_build(KDTree64 *tree, const LidarPoint *pts, int32_t count);
void kdtree64_free(KDTree64 *tree);

/* Exact 1-NN and K-NN search using memory64 indexing, relaxed-SIMD distance, and tail calls */
int32_t kdtree64_nearest1(const KDTree64 *tree, float qx, float qy, float qz, float *out_dist2);
void kdtree64_knn(const KDTree64 *tree, float qx, float qy, float qz,
                  int32_t k, float max_dist2, KDResult *res);

#endif /* KDTREE64_H */
