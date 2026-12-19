#pragma once

#include "scene.hpp"

namespace bvh8 {

struct BVH2Node {
    AABB bounds;
    uint32_t left;       // child index (if count == 0)
    uint32_t right;      // child index (if count == 0)
    uint32_t first_prim; // index into prim_indices (if count > 0)
    uint32_t prim_count; // > 0 means leaf
};

struct BVH2 {
    BVH2Node* nodes;
    uint32_t node_count;
    uint32_t* prim_indices;
    uint32_t prim_count;

    // Ylitie et al. (2017) DP collapse tables:
    // cost[node * 8 + (i-1)] = min SAH cost to distribute subtree `node` into `i` slots (i in 1..8)
    // decision[node * 8 + (i-1)]:
    //   0 => leaf (only for i == 1)
    //   1 => internal node (for i == 1: start a new BVH8 node here)
    //   2..7 => split `i` slots into `k` for left child and `i - k` for right child (encoded as 10 + k)
    float* dp_cost;
    uint8_t* dp_decision;
};

void build_sah_bvh2(const Scene& scene, BVH2* out);
void compute_cwbvh_dp_costs(BVH2* bvh2);

} // namespace bvh8
