#ifndef CHIBA_H
#define CHIBA_H

#include "glorp_shim.h"
#include <stdint.h>

typedef struct {
    int32_t u;
    int32_t v;
} EdgePair;

typedef struct {
    int32_t n;
    int32_t m;          // undirected edge count
    int32_t *deg;       // [n]
    int32_t *dag_off;   // [n + 1]
    int32_t *dag_adj;   // [m] sorted ascending per vertex
} ChibaGraph;

typedef struct {
    uint64_t total_triangles;
    uint64_t total_wedges;
    float transitivity;
    uint64_t tri_hash;
    uint64_t clust_hash;
} ChibaMetrics;

ChibaGraph *chiba_build_from_edges(int32_t n, const EdgePair *edges, int32_t num_raw);
ChibaMetrics chiba_count_and_cluster(const ChibaGraph *g);

/* Deterministic graph generators */
ChibaGraph *gen_barabasi_albert(int32_t n, int32_t m_attach, uint64_t seed);
ChibaGraph *gen_watts_strogatz(int32_t n, int32_t k_half, uint64_t seed);
ChibaGraph *gen_planted_cliques(int32_t num_cliques, int32_t clique_sz, uint64_t seed);
ChibaGraph *gen_tri_grid(int32_t rows, int32_t cols);
ChibaGraph *gen_erdos_renyi(int32_t n, uint32_t thresh_pct, uint64_t seed);

#endif
