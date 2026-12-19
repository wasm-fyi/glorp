#include "cfg_graph.h"
#include "glorp_shim.h"

void cfg_init(CfgDigraph *g, int n) {
    g->n = n;
    g->m = 0;
    g->all_mask = (n >= 64) ? ~0ULL : ((1ULL << n) - 1ULL);
    for (int i = 0; i < CFG_MAX_V; i++) {
        g->out_adj[i] = 0ULL;
        g->in_adj[i] = 0ULL;
    }
}

void cfg_add_edge(CfgDigraph *g, int u, int v) {
    if (u < 0 || u >= g->n || v < 0 || v >= g->n || u == v) {
        return;
    }
    uint64_t vbit = 1ULL << v;
    if ((g->out_adj[u] & vbit) == 0ULL) {
        g->out_adj[u] |= vbit;
        g->in_adj[v] |= (1ULL << u);
        g->m++;
    }
}

void cfg_generate_sparse(CfgDigraph *g, int n, int extra_back_edges, uint64_t seed) {
    cfg_init(g, n);
    uint64_t st = seed;

    /* Structured CFG backbone: sequential fallthrough, if-else diamonds, and loop headers. */
    for (int u = 0; u < n - 1; u++) {
        cfg_add_edge(g, u, u + 1);
        uint64_t r = glorp_splitmix64(&st);
        if ((r & 3ULL) == 0ULL && u + 2 < n) {
            cfg_add_edge(g, u, u + 2);
        }
        if ((r & 7ULL) == 1ULL && u + 3 < n) {
            cfg_add_edge(g, u, u + 3);
        }
        /* Natural loop back-edge to a nearby header */
        if (u >= 3 && ((r >> 4) % 5ULL) == 0ULL) {
            int hdr = u - 1 - (int)((r >> 8) % 3ULL);
            if (hdr >= 0) {
                cfg_add_edge(g, u, hdr);
            }
        }
    }

    /* Irreducible / multi-entry loop back-edges and cross-branch jumps. */
    for (int k = 0; k < extra_back_edges; k++) {
        uint64_t r1 = glorp_splitmix64(&st);
        uint64_t r2 = glorp_splitmix64(&st);
        int u = (int)(r1 % (uint64_t)n);
        int v = (int)(r2 % (uint64_t)n);
        if (u != v) {
            cfg_add_edge(g, u, v);
        }
    }
}

uint64_t cfg_reach_in(const CfgDigraph *g, uint64_t seeds, uint64_t allowed) {
    uint64_t visited = seeds & allowed;
    uint64_t frontier = visited;
    while (frontier != 0ULL) {
        uint64_t next_frontier = 0ULL;
        uint64_t f = frontier;
        while (f != 0ULL) {
            int u = __builtin_ctzll(f);
            f &= f - 1ULL;
            next_frontier |= g->out_adj[u] & allowed;
        }
        next_frontier &= ~visited;
        visited |= next_frontier;
        frontier = next_frontier;
    }
    return visited;
}

uint64_t cfg_rev_reach_in(const CfgDigraph *g, uint64_t targets, uint64_t allowed) {
    uint64_t visited = targets & allowed;
    uint64_t frontier = visited;
    while (frontier != 0ULL) {
        uint64_t next_frontier = 0ULL;
        uint64_t f = frontier;
        while (f != 0ULL) {
            int u = __builtin_ctzll(f);
            f &= f - 1ULL;
            next_frontier |= g->in_adj[u] & allowed;
        }
        next_frontier &= ~visited;
        visited |= next_frontier;
        frontier = next_frontier;
    }
    return visited;
}

int cfg_weak_components(const CfgDigraph *g, uint64_t allowed, uint64_t *comps, int max_comps) {
    uint64_t rem = allowed;
    int count = 0;
    while (rem != 0ULL && count < max_comps) {
        int seed = __builtin_ctzll(rem);
        uint64_t comp = 1ULL << seed;
        uint64_t frontier = comp;
        while (frontier != 0ULL) {
            uint64_t nxt = 0ULL;
            uint64_t f = frontier;
            while (f != 0ULL) {
                int u = __builtin_ctzll(f);
                f &= f - 1ULL;
                nxt |= (g->out_adj[u] | g->in_adj[u]) & rem;
            }
            nxt &= ~comp;
            comp |= nxt;
            frontier = nxt;
        }
        comps[count++] = comp;
        rem &= ~comp;
    }
    return count;
}
