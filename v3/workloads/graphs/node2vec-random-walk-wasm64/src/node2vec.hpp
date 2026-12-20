#pragma once

#include <stdint.h>
#include "csr_graph.hpp"
#include "alias_table.hpp"

struct Node2VecParams {
    float p;
    float q;
    uint32_t walks_per_node;
    uint32_t walk_len;
    uint32_t window_size;
    uint32_t emb_dim;
};

struct WalkStats {
    uint64_t total_steps;
    uint64_t return_steps;
    uint64_t stay_close_steps;
    uint64_t outward_steps;
    uint64_t embedding_hash;
    uint64_t walk_hash;
};

WalkStats run_node2vec_regime(const CsrGraph *g, const Node2VecParams &params, uint64_t seed);
