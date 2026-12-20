#ifndef COVER_TREE_H
#define COVER_TREE_H

#include <stdint.h>
#include "metric.h"

#define MAX_LEVEL 6
#define MIN_LEVEL (-12)

typedef struct CTNode {
    int32_t pt_id;
    int32_t level;
    int32_t first_child; // index into child link pool, or -1 if no explicit children at level-1
    int32_t num_children;
    int32_t next_sibling;
} CTNode;

typedef struct {
    CTNode *nodes;
    int32_t num_nodes;
    int32_t cap_nodes;
    int32_t root_id;
    const float *points;
    int32_t num_points;
    int32_t dist_evals;
} CoverTree;

void ct_init(CoverTree *ct, const float *points, int32_t num_points);
int32_t ct_verify_invariants(const CoverTree *ct);
int32_t ct_knn(CoverTree *ct, const float *query, int32_t k, int32_t *out_ids, float *out_dists);

#endif
