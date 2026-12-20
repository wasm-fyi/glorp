#include "cfg.h"

CfgGraph *cfg_create(int32_t n, int32_t edge_cap) {
    CfgGraph *g = (CfgGraph *)glorp_calloc(1, sizeof(CfgGraph));
    g->n = n;
    g->edge_cap = edge_cap;
    g->fwd_head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    g->rev_head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) {
        g->fwd_head[i] = -1;
        g->rev_head[i] = -1;
    }
    g->fwd_to = (int32_t *)glorp_malloc((size_t)edge_cap * sizeof(int32_t));
    g->fwd_next = (int32_t *)glorp_malloc((size_t)edge_cap * sizeof(int32_t));
    g->rev_to = (int32_t *)glorp_malloc((size_t)edge_cap * sizeof(int32_t));
    g->rev_next = (int32_t *)glorp_malloc((size_t)edge_cap * sizeof(int32_t));
    return g;
}

void cfg_add_edge(CfgGraph *g, int32_t u, int32_t v) {
    if (u < 0 || u >= g->n || v < 0 || v >= g->n) return;
    if (g->fwd_cnt >= g->edge_cap || g->rev_cnt >= g->edge_cap) return;

    int32_t fi = g->fwd_cnt++;
    g->fwd_to[fi] = v;
    g->fwd_next[fi] = g->fwd_head[u];
    g->fwd_head[u] = fi;

    int32_t ri = g->rev_cnt++;
    g->rev_to[ri] = u;
    g->rev_next[ri] = g->rev_head[v];
    g->rev_head[v] = ri;

    g->m++;
}

/*
 * Generate diverse synthetic CFGs:
 *   mode 0: Reducible structured control flow (nested diamonds + natural loops + switches)
 *   mode 1: Irreducible multi-entry loops + cross-jumps + unreachable islands
 *   mode 2: Deep spine with long backedges and sparse forward skips
 */
CfgGraph *cfg_generate_synthetic(int32_t n, int32_t mode, uint64_t seed) {
    int32_t edge_cap = n * 4 + 32;
    CfgGraph *g = cfg_create(n, edge_cap);
    uint64_t rng = seed;

    int32_t reachable_limit = (mode == 1) ? (n - n / 16) : n;

    if (mode == 0) {
        int32_t i = 0;
        while (i + 1 < reachable_limit) {
            uint64_t r = glorp_splitmix64(&rng);
            if ((r % 5) == 0 && i + 4 < reachable_limit) {
                /* Diamond + optional loop backedge */
                cfg_add_edge(g, i, i + 1);
                cfg_add_edge(g, i, i + 2);
                cfg_add_edge(g, i + 1, i + 3);
                cfg_add_edge(g, i + 2, i + 3);
                if ((r & 16) && i > 2) {
                    cfg_add_edge(g, i + 3, i);
                }
                cfg_add_edge(g, i + 3, i + 4);
                i += 4;
            } else if ((r % 5) == 1 && i + 6 < reachable_limit) {
                /* 3-way switch merge */
                cfg_add_edge(g, i, i + 1);
                cfg_add_edge(g, i, i + 2);
                cfg_add_edge(g, i, i + 3);
                cfg_add_edge(g, i + 1, i + 4);
                cfg_add_edge(g, i + 2, i + 4);
                cfg_add_edge(g, i + 3, i + 4);
                cfg_add_edge(g, i + 4, i + 5);
                i += 5;
            } else {
                cfg_add_edge(g, i, i + 1);
                if ((r & 3) == 0 && i + 3 < reachable_limit) {
                    cfg_add_edge(g, i, i + 2 + (int32_t)(r % 3));
                }
                i++;
            }
        }
    } else if (mode == 1) {
        /* Irreducible multi-entry loops + random forward/backward edges */
        for (int32_t i = 0; i + 1 < reachable_limit; i++) {
            cfg_add_edge(g, i, i + 1);
            uint64_t r = glorp_splitmix64(&rng);
            if ((i % 7) == 0 && i + 5 < reachable_limit) {
                /* Two-entry irreducible cycle: i -> i+1 and i -> i+3, with i+2 <-> i+3 */
                cfg_add_edge(g, i, i + 3);
                cfg_add_edge(g, i + 2, i + 3);
                cfg_add_edge(g, i + 3, i + 2);
                cfg_add_edge(g, i + 3, i + 4);
            } else {
                int32_t span = 2 + (int32_t)(r % 13);
                if (i + span < reachable_limit) {
                    cfg_add_edge(g, i, i + span);
                }
                if ((r & 7) == 0 && i > 4) {
                    int32_t back = 1 + (int32_t)((r >> 8) % (uint64_t)(i < 16 ? i : 16));
                    cfg_add_edge(g, i, i - back);
                }
            }
        }
        /* Unreachable cycle island */
        for (int32_t i = reachable_limit; i + 1 < n; i++) {
            cfg_add_edge(g, i, i + 1);
        }
        if (reachable_limit < n - 1) {
            cfg_add_edge(g, n - 1, reachable_limit);
        }
    } else {
        /* Deep spine with sparse cross-edges */
        for (int32_t i = 0; i + 1 < n; i++) {
            cfg_add_edge(g, i, i + 1);
            uint64_t r = glorp_splitmix64(&rng);
            if ((r % 3) == 0) {
                int32_t tgt = (int32_t)(r % (uint64_t)n);
                if (tgt != i) cfg_add_edge(g, i, tgt);
            }
        }
    }

    return g;
}
