#ifndef WL_HPP
#define WL_HPP

#include <stdint.h>
#include <stddef.h>

namespace wl {

struct Graph {
    int32_t n = 0;
    int32_t m = 0;
    int32_t *xadj = nullptr;
    int32_t *adj = nullptr;
    uint32_t *node_labels = nullptr;
    uint8_t *adj_mat = nullptr; // n * n adjacency matrix for O(1) 2-WL lookup
};

struct HistEntry {
    uint64_t key;   // Combined (iter, color_hash)
    uint32_t count;
};

struct WL1Result {
    uint64_t canonical_hash;
    int32_t rounds_run;
    int32_t num_classes;
    HistEntry *hist;
    int32_t hist_len;
};

struct WL2Result {
    uint64_t canonical_hash;
    int32_t rounds_run;
    int32_t num_pair_classes;
};

Graph *create_graph(int32_t n, const int32_t *u_list, const int32_t *v_list, int32_t m, const uint32_t *labels);
Graph *permute_graph(const Graph *g, uint64_t seed);

WL1Result run_1wl(const Graph *g, int32_t max_iters);
WL2Result run_2fwl(const Graph *g, int32_t max_iters);

uint64_t wl1_kernel_dot(const WL1Result &a, const WL1Result &b);

// Corpus builders
Graph *build_cycle_graph(int32_t n);
Graph *build_disjoint_triangles(int32_t num_tri);
Graph *build_petersen(void);
Graph *build_prism_c5(void);
Graph *build_hypercube_q3(void);
Graph *build_wagner_m4(void);
Graph *build_regular_circulant(int32_t n, const int32_t *steps, int32_t num_steps);
Graph *build_random_graph(int32_t n, int32_t avg_deg, uint64_t seed);

} // namespace wl

#endif
