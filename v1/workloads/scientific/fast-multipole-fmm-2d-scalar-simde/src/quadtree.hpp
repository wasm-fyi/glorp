#pragma once

#include <stdint.h>
#include <stddef.h>
#include "complex_simd.hpp"

namespace fmm {

struct Particle {
    double x;
    double y;
    double q;
    uint32_t orig_idx;
    uint64_t morton;
};

struct PotentialField {
    double phi;
    double fx;
    double fy;
};

struct InteractionList {
    int32_t *items;
    int32_t count;
    int32_t cap;

    void init() {
        items = nullptr;
        count = 0;
        cap = 0;
    }
    void push(int32_t v);
};

struct QuadNode {
    double cx;
    double cy;
    double half_size;
    int32_t parent;
    int32_t children[4];
    int32_t level;
    int32_t p_begin;
    int32_t p_count;
    bool is_leaf;

    Complex M[FMM_TERMS];
    Complex L[FMM_TERMS];

    InteractionList list1; // Near-field direct leaves (P2P)
    InteractionList list2; // Well-separated boxes (M2L)
    InteractionList list3; // Far small boxes from leaf (M2P)
    InteractionList list4; // Far small leaves to box (P2L)
};

struct QuadTree {
    QuadNode *nodes;
    int32_t num_nodes;
    int32_t max_nodes;
    int32_t max_level;
    int32_t max_leaf_particles;

    // Level-indexed node lists for bottom-up (M2M) and top-down (L2L) passes
    int32_t *level_nodes;
    int32_t level_offsets[16];
    int32_t level_counts[16];

    // Tree statistics
    int32_t num_leaves;
    int32_t total_list1;
    int32_t total_list2;
    int32_t total_list3;
    int32_t total_list4;

    void build(Particle *particles, int32_t n, int32_t leaf_cap, int32_t depth_cap);
    void build_interaction_lists();

private:
    int32_t alloc_node(double cx, double cy, double hs, int32_t parent, int32_t level,
                       int32_t begin, int32_t count);
    void subdivide(int32_t node_idx, Particle *particles, Particle *scratch);
    void classify_pair(int32_t target_idx, int32_t source_idx);
};

uint64_t morton_encode_2d(double x, double y, double min_x, double min_y, double inv_span);

} // namespace fmm
