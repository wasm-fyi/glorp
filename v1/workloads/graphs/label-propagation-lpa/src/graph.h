#ifndef GRAPH_H
#define GRAPH_H

#include <stdint.h>

typedef struct {
    uint32_t n;
    uint32_t m_dir;
    uint32_t *row_ptr;
    uint32_t *col_idx;
    uint32_t *edge_w;
    uint64_t *strength;
    uint64_t total_weight_2m;
} WeightedGraph;

WeightedGraph *graph_build_sbm(uint32_t n, uint32_t clusters, uint32_t intra_deg, uint64_t seed);
WeightedGraph *graph_build_heterogeneous(uint32_t n, uint32_t clusters, uint64_t seed);

#endif
