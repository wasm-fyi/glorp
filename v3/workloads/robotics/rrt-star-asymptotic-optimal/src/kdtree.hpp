#ifndef RRT_STAR_KDTREE_HPP
#define RRT_STAR_KDTREE_HPP

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

namespace rrtstar {

static constexpr int32_t DIM = 4; /* (x, y, z, yaw) */
static constexpr int32_t MAX_RRT_NODES = 960;
static constexpr int32_t MAX_NEAR = 64;

struct State4 {
    float q[4];
};

struct KdNode {
    int32_t node_idx;
    int32_t split_dim;
    int32_t left;
    int32_t right;
    State4 pos;
};

struct KdTree {
    KdNode *pool;
    int32_t count;
    int32_t capacity;

    void init(int32_t cap);
    void insert(int32_t node_idx, const State4 &pos);
    int32_t nearest(const State4 &query, float *best_d2_out) const;
    int32_t near_radius(const State4 &query, float radius, int32_t *out_idx, int32_t max_out) const;
};

float state_dist(const State4 &a, const State4 &b);
float state_dist2(const State4 &a, const State4 &b);

} // namespace rrtstar

#endif
