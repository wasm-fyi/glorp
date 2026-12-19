#ifndef SW_MINCUT_H
#define SW_MINCUT_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int32_t n;
    int32_t stride; // padded to multiple of 4 for aligned SIMD128 operations
    int32_t *wmat;  // n * stride symmetric non-negative weights
    int32_t *orig_wmat;
} DenseWeightedGraph;

typedef struct {
    int32_t min_cut;
    int32_t verified_cut;
    int32_t side_a_count;
    int32_t side_b_count;
    int32_t min_degree;
    uint64_t part_hash;
} MinCutResult;

DenseWeightedGraph *make_dense_graph(int32_t n);
void add_undirected_weight(DenseWeightedGraph *g, int32_t u, int32_t v, int32_t w);
MinCutResult solve_stoer_wagner(DenseWeightedGraph *g);

#endif
