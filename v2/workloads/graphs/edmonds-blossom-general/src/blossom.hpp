#pragma once

#include <stdint.h>
#include "graph.hpp"

struct BlossomResult {
    int32_t matching_size = 0;
    int32_t* match = nullptr; // size g.num_vertices, -1 if unmatched

    // Telemetry
    uint64_t augmentations = 0;
    uint64_t blossoms_contracted = 0;
    uint64_t nested_contractions = 0;
    uint64_t bfs_edges_scanned = 0;
    uint64_t lca_steps = 0;

    // Gallai-Edmonds optimality certificate
    bool certificate_valid = false;
    int32_t ge_d_count = 0;
    int32_t ge_a_count = 0;
    int32_t ge_c_count = 0;
    int32_t odd_components = 0;
};

class BlossomSolver {
public:
    BlossomResult solve(const CsrGraph& g, bool use_warm_start);

private:
    int32_t n_ = 0;
    const CsrGraph* g_ = nullptr;
    int32_t* match_ = nullptr;
    int32_t* parent_ = nullptr;
    int32_t* base_ = nullptr;
    uint8_t* state_ = nullptr;      // 0=UNVISITED, 1=EVEN, 2=ODD
    uint8_t* in_blossom_ = nullptr; // temporary odd-cycle marker
    int32_t* queue_ = nullptr;
    int32_t* lca_stamp_ = nullptr;
    int32_t cur_stamp_ = 0;

    uint64_t blossoms_contracted_ = 0;
    uint64_t nested_contractions_ = 0;
    uint64_t bfs_edges_scanned_ = 0;
    uint64_t lca_steps_ = 0;

    void karp_sipser_warm_start();
    int32_t find_lca(int32_t a, int32_t b);
    void mark_path(int32_t v, int32_t lca, int32_t child);
    void contract_blossom(int32_t u, int32_t v, int32_t& q_tail);
    int32_t find_augmenting_path(int32_t root);
    void augment_path(int32_t endpoint);
    bool verify_gallai_edmonds(BlossomResult& res);
};
