#ifndef GLORP_VAMANA_HPP
#define GLORP_VAMANA_HPP

#include <stddef.h>
#include <stdint.h>
#include "vector_slab.hpp"

namespace diskann {

static constexpr uint32_t MAX_R = 16;          // Maximum out-degree R
static constexpr uint32_t L_BUILD = 32;        // Build-time beam width
static constexpr uint32_t L_SEARCH = 40;       // Query-time beam width
static constexpr uint32_t MAX_CANDIDATES = 128;// Cap on candidate pool per RobustPrune
static constexpr uint32_t TOP_K = 10;          // Recall@10 evaluation

struct Candidate {
    uint32_t id;
    float dist;
    uint8_t expanded;
};

struct SearchStats {
    uint32_t hops;
    uint32_t dist_comps;
    uint32_t visited_count;
};

struct RecallReport {
    uint32_t total_queries;
    uint32_t hits_at_k;
    uint32_t total_hops;
    uint32_t total_dist_comps;
    int64_t sq8_score_acc;
};

class VamanaIndex {
public:
    VectorSlab *slab;
    uint32_t max_nodes;
    uint32_t medoid;

    // Flat Memory64 adjacency table: node i has degree deg[i] <= MAX_R at edges[i * MAX_R ..]
    uint32_t *edges;
    uint16_t *deg;
    uint8_t  *deleted;

    // Epoch-stamped visited table (O(1) reset between searches, bulk-zero on wrap)
    uint32_t *visited_epoch;
    uint32_t cur_epoch;

    // Reusable scratch buffers (zero allocation inside inner search/prune loops)
    Candidate *beam_buf;
    Candidate *visited_buf;
    Candidate *prune_buf;
    uint32_t  *perm_buf;

    void init(VectorSlab *vec_slab, uint32_t capacity);
    void build_two_pass(uint64_t seed, float alpha1, float alpha2);

    // DiskANN Algorithm 1: GreedySearch(start, query, K, L)
    // Populates out_topk[0..out_k) and optionally out_visited[0..out_v).
    SearchStats greedy_search(
        const float *query,
        uint32_t k,
        uint32_t L,
        Candidate *out_topk,
        uint32_t *out_k,
        Candidate *out_visited,
        uint32_t *out_v,
        uint32_t max_visited
    );

    // DiskANN Algorithm 2: RobustPrune(p, candidates, alpha, R)
    void robust_prune(uint32_t p, Candidate *cand, uint32_t cand_len, float alpha, uint32_t R);

    // Insert a single new node into an existing Vamana graph (online FreshDiskANN insert)
    void insert_node(uint32_t p, float alpha);

    // Mark a batch of nodes deleted and repair all incoming edges via RobustPrune
    uint32_t consolidate_deletes(const uint32_t *del_ids, uint32_t num_del, float alpha);

    // Exact brute-force L2 scan for ground-truth Recall@K evaluation
    void exact_knn(const float *query, uint32_t k, Candidate *out_topk) const;

    // Evaluate Recall@K + SQ8 relaxed-SIMD reranking over a query batch
    RecallReport evaluate_queries(uint32_t num_queries, uint64_t seed);

    // Verify strict graph invariants (no self-loops, deg <= MAX_R, no deleted targets, no duplicates)
    uint64_t hash_and_validate_graph() const;

private:
    void next_epoch();
    void init_random_graph(uint64_t seed);
    void run_build_pass(uint64_t seed, float alpha);
    void add_reverse_edge(uint32_t from, uint32_t to, float alpha);
    static void sort_candidates(Candidate *arr, uint32_t len);
    static bool cand_less(const Candidate &a, const Candidate &b);
};

} // namespace diskann

#endif // GLORP_VAMANA_HPP
