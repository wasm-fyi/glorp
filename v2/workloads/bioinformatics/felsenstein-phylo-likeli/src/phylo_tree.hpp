#ifndef PHYLO_TREE_HPP
#define PHYLO_TREE_HPP

#include "gtr_model.hpp"
#include <stdint.h>
#include <wasm_simd128.h>

static constexpr int NUM_TAXA = 48;
static constexpr int NUM_NODES = 2 * NUM_TAXA - 1; // 95
static constexpr int NUM_SITES = 256;

struct PhyloNode {
    int left;        // -1 for tip
    int right;       // -1 for tip
    int parent;      // -1 for root
    double branch;   // branch length to parent
    bool is_tip;
};

struct PruneSummary {
    double log_likelihood;
    uint32_t rescale_events;
    int32_t clamped_site_score;
};

struct PhyloWorkspace {
    PhyloNode nodes[NUM_NODES];
    int root;
    int post_order[NUM_NODES];
    int post_len;

    // DNA alignment: IUPAC code 0..15 bitmask (1=A, 2=C, 4=G, 8=T)
    uint8_t tips[NUM_TAXA][NUM_SITES];
    int32_t site_weights[NUM_SITES];

    // Conditional likelihoods: [node][cat][site] -> 4 floats (A,C,G,T)
    // Allocated dynamically via glorp_malloc to keep binary small & test heap reset
    v128_t* clv;       // NUM_NODES * 4 * NUM_SITES
    int32_t* scale_exp; // NUM_NODES * 4 * NUM_SITES (power-of-2 exponent offsets)
};

PhyloWorkspace* create_phylo_workspace(uint64_t seed, const GtrGammaModel& true_model);
void build_post_order(PhyloWorkspace* ws);
PruneSummary felsenstein_log_likelihood(PhyloWorkspace* ws, const GtrGammaModel& model);
double optimize_branches_and_nni(PhyloWorkspace* ws, const GtrGammaModel& model, int rounds);

#endif // PHYLO_TREE_HPP
