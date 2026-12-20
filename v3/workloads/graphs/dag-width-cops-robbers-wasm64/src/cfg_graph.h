#ifndef CFG_GRAPH_H
#define CFG_GRAPH_H

#include <stdint.h>
#include <stddef.h>

#define CFG_MAX_V 48

typedef struct {
    int n;
    int m;
    uint64_t all_mask;
    uint64_t out_adj[CFG_MAX_V];
    uint64_t in_adj[CFG_MAX_V];
} CfgDigraph;

void cfg_init(CfgDigraph *g, int n);
void cfg_add_edge(CfgDigraph *g, int u, int v);
void cfg_generate_sparse(CfgDigraph *g, int n, int extra_back_edges, uint64_t seed);

/* Directed reachability from `seeds` within `allowed` vertices (BFS via bitmasks). */
uint64_t cfg_reach_in(const CfgDigraph *g, uint64_t seeds, uint64_t allowed);

/* Reverse reachability into `targets` within `allowed` vertices. */
uint64_t cfg_rev_reach_in(const CfgDigraph *g, uint64_t targets, uint64_t allowed);

/* Decompose `allowed` into maximal weakly-connected robber components of G[allowed].
 * Returns component count and writes vertex bitmasks into `comps`. */
int cfg_weak_components(const CfgDigraph *g, uint64_t allowed, uint64_t *comps, int max_comps);

#endif /* CFG_GRAPH_H */
