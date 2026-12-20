#ifndef CFG_H
#define CFG_H

#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

typedef struct {
    int32_t n;
    int32_t m;
    int32_t entry;
    int32_t *fwd_head;
    int32_t *fwd_to;
    int32_t *fwd_next;
    int32_t *rev_head;
    int32_t *rev_to;
    int32_t *rev_next;
    int32_t edge_cap;
    int32_t fwd_cnt;
    int32_t rev_cnt;
} CfgGraph;

typedef struct {
    int32_t n;
    int32_t dfs_count;
    int32_t *dfn;       /* node -> 1-based dfs number, 0 if unreachable */
    int32_t *vertex;    /* 1-based dfs number -> node */
    int32_t *parent;    /* DFS tree parent (node-indexed) */
    int32_t *semi;      /* semi-dominator node-indexed (stores dfn of semidom) */
    int32_t *idom;      /* immediate dominator (node-indexed, -1 if unreachable or entry) */
    int32_t *ancestor;
    int32_t *label;
    int32_t *size;
    int32_t *child;
    int32_t *bucket_head;
    int32_t *bucket_next;
    /* Dominator tree children CSR + Euler tour */
    int32_t *dom_head;
    int32_t *dom_next;
    int32_t *tin;
    int32_t *tout;
    /* Dominance frontier summary hash/counts */
    int32_t *df_count;
    uint64_t df_hash;
} DomResult;

CfgGraph *cfg_create(int32_t n, int32_t edge_cap);
void cfg_add_edge(CfgGraph *g, int32_t u, int32_t v);
CfgGraph *cfg_generate_synthetic(int32_t n, int32_t mode, uint64_t seed);

DomResult *dom_result_alloc(int32_t n);
void lengauer_tarjan_solve(const CfgGraph *g, DomResult *res);
void compute_dom_tree_and_df(const CfgGraph *g, DomResult *res);
void verify_against_iterative_chk(const CfgGraph *g, const DomResult *lt);

#endif
