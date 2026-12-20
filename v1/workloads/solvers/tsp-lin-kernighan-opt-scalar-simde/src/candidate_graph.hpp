#ifndef LK_CANDIDATE_GRAPH_HPP
#define LK_CANDIDATE_GRAPH_HPP

#include <stdint.h>

namespace tsp {

static constexpr int MAX_CANDS = 24;

struct CandidateEdge {
    int32_t to;
    int32_t dist;
    int32_t alpha;
};

struct TSPInstance {
    int32_t n;
    int32_t optimal_hint; // 0 if unknown, >0 if exact optimum known (e.g. grid)
    float *x;
    float *y;
    int32_t *dist; // n * n flat EUC_2D integer distance matrix
    int32_t *pi;   // Held-Karp Lagrangian node potentials
    int32_t cand_count[512];
    CandidateEdge cands[512][MAX_CANDS];
    int64_t hk_lower_bound;
};

/// Allocates and initializes distance matrix using SIMD128 f32x4 vectorized Euclidean norm,
/// computes Held-Karp 1-tree Lagrangian lower bound, and builds alpha-sorted candidate lists.
void build_candidate_graph(TSPInstance &inst);

inline int32_t edge_cost(const TSPInstance &inst, int32_t a, int32_t b) {
    return inst.dist[a * inst.n + b];
}

} // namespace tsp

#endif
