#ifndef HLD_RMQ_H
#define HLD_RMQ_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int32_t sum;
    int32_t max_val;
    uint32_t xor_val;
} PathAgg;

typedef struct {
    uint32_t n;
    uint32_t edge_cnt;
    int32_t *head;
    int32_t *to;
    int32_t *next;

    int32_t *node_val;
    int32_t *parent;
    int32_t *depth;
    int32_t *sz;
    int32_t *heavy;
    int32_t *chain_head;
    int32_t *tin;
    int32_t *tout;
    int32_t *flat_node;

    // Euler-tour Sparse Table for O(1) LCA
    uint32_t euler_len;
    uint32_t lca_k_max;
    int32_t *euler_node;
    int32_t *euler_depth;
    int32_t *first_occ;
    int32_t *lg2;
    int32_t *st_lca; // [lca_k_max * euler_len] storing Euler indices

    // HLD flat-array Sparse Table for static O(1) per-chain max RMQ
    uint32_t flat_k_max;
    int32_t *st_flat_max; // [flat_k_max * n]

    // Iterative Segment Tree over HLD flat array for dynamic point updates + sum/max/xor
    int32_t *seg_sum;
    int32_t *seg_max;
    uint32_t *seg_xor;
} HldTree;

HldTree *hld_create(uint32_t n);
void hld_add_edge(HldTree *t, int32_t u, int32_t v);
void hld_set_init_val(HldTree *t, int32_t u, int32_t val);
void hld_build(HldTree *t, int32_t root);

int32_t hld_lca_rmq(const HldTree *t, int32_t u, int32_t v);
int32_t hld_lca_walk(const HldTree *t, int32_t u, int32_t v);

void hld_update_node(HldTree *t, int32_t u, int32_t new_val);
PathAgg hld_query_path(const HldTree *t, int32_t u, int32_t v);
int32_t hld_query_path_static_rmq(const HldTree *t, int32_t u, int32_t v);
PathAgg hld_query_subtree(const HldTree *t, int32_t u);
int32_t hld_simd_flat_max(const HldTree *t, uint32_t l, uint32_t r);

#endif
