#ifndef JOHNSON_H
#define JOHNSON_H

#include <stdint.h>

typedef struct {
    uint32_t u;
    uint32_t v;
    int32_t w;
} WeightedDirEdge;

typedef struct {
    uint32_t n;
    uint32_t m;
    uint32_t *head;
    uint32_t *to;
    int32_t *w;
} SparseGraph;

typedef struct {
    uint8_t has_negative_cycle;
    uint32_t reachable_pairs;
    int64_t diameter;
    int64_t min_dist;
    uint64_t sum_hash;
    uint64_t digest;
} JohnsonReport;

SparseGraph build_sparse_graph(uint32_t n, const WeightedDirEdge *edges, uint32_t m);
JohnsonReport solve_johnson_apsp(const SparseGraph *g);

#endif
