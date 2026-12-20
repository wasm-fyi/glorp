#include "graph.h"
#include "glorp_shim.h"

void graph_init(Graph *g, uint32_t n) {
    if (n > MAX_VERTS) n = MAX_VERTS;
    g->n = n;
    g->m = 0;
    for (uint32_t i = 0; i < MAX_VERTS; i++) {
        bs_zero(&g->adj[i]);
        g->deg[i] = 0;
    }
}

void graph_add_edge(Graph *g, uint32_t u, uint32_t v) {
    if (u >= g->n || v >= g->n || u == v) return;
    if (!bs_test(&g->adj[u], v)) {
        bs_set(&g->adj[u], v);
        bs_set(&g->adj[v], u);
        g->deg[u]++;
        g->deg[v]++;
        g->m++;
    }
}

void gen_erdos_renyi(Graph *g, uint32_t n, uint32_t permille_p, uint64_t seed) {
    graph_init(g, n);
    uint64_t rng = seed;
    for (uint32_t u = 0; u < g->n; u++) {
        for (uint32_t v = u + 1; v < g->n; v++) {
            uint64_t r = glorp_splitmix64(&rng) % 1000ULL;
            if (r < permille_p) {
                graph_add_edge(g, u, v);
            }
        }
    }
}

void gen_planted_deceptive(Graph *g, uint32_t n, uint32_t clique_sz, uint32_t bg_permille, uint64_t seed) {
    graph_init(g, n);
    uint64_t rng = seed;
    uint32_t perm[MAX_VERTS];
    for (uint32_t i = 0; i < g->n; i++) perm[i] = i;
    for (uint32_t i = g->n - 1; i > 0; i--) {
        uint32_t j = (uint32_t)(glorp_splitmix64(&rng) % (i + 1));
        uint32_t tmp = perm[i];
        perm[i] = perm[j];
        perm[j] = tmp;
    }

    /* Background random edges */
    for (uint32_t u = 0; u < g->n; u++) {
        for (uint32_t v = u + 1; v < g->n; v++) {
            if ((glorp_splitmix64(&rng) % 1000ULL) < bg_permille) {
                graph_add_edge(g, u, v);
            }
        }
    }

    /* Planted exact clique */
    if (clique_sz > g->n) clique_sz = g->n;
    for (uint32_t i = 0; i < clique_sz; i++) {
        for (uint32_t j = i + 1; j < clique_sz; j++) {
            graph_add_edge(g, perm[i], perm[j]);
        }
    }

    /* Plant a near-clique (missing a few edges) of size clique_sz + 2 to challenge pruning */
    uint32_t decoy = clique_sz + 2;
    if (decoy <= g->n) {
        uint32_t offset = (g->n >= clique_sz + decoy) ? clique_sz : (g->n - decoy);
        for (uint32_t i = 0; i < decoy; i++) {
            for (uint32_t j = i + 1; j < decoy; j++) {
                if ((i == 0 && j == 1) || (i == 2 && j == 3) || (i + 1 == j && (i % 5 == 0))) {
                    continue;
                }
                graph_add_edge(g, perm[offset + i], perm[offset + j]);
            }
        }
    }
}

void gen_turan_perturbed(Graph *g, uint32_t n, uint32_t parts, uint32_t drop_permille, uint64_t seed) {
    graph_init(g, n);
    if (parts < 2) parts = 2;
    uint64_t rng = seed;
    for (uint32_t u = 0; u < g->n; u++) {
        for (uint32_t v = u + 1; v < g->n; v++) {
            if ((u % parts) != (v % parts)) {
                if ((glorp_splitmix64(&rng) % 1000ULL) >= drop_permille) {
                    graph_add_edge(g, u, v);
                }
            }
        }
    }
}

void gen_mycielski_boosted(Graph *g, uint32_t order, uint32_t extra_cliques, uint64_t seed) {
    /* Start from C5 (5 vertices), apply Mycielski transforms up to MAX_VERTS */
    uint32_t cur_n = 5;
    uint8_t adj_small[MAX_VERTS][MAX_VERTS];
    for (uint32_t i = 0; i < MAX_VERTS; i++) {
        for (uint32_t j = 0; j < MAX_VERTS; j++) adj_small[i][j] = 0;
    }
    for (uint32_t i = 0; i < 5; i++) {
        uint32_t nxt = (i + 1) % 5;
        adj_small[i][nxt] = 1;
        adj_small[nxt][i] = 1;
    }
    for (uint32_t step = 0; step < order; step++) {
        uint32_t next_n = 2 * cur_n + 1;
        if (next_n > MAX_VERTS) break;
        uint32_t w = 2 * cur_n;
        for (uint32_t i = 0; i < cur_n; i++) {
            uint32_t ui = cur_n + i;
            for (uint32_t j = 0; j < cur_n; j++) {
                if (adj_small[i][j]) {
                    adj_small[ui][j] = 1;
                    adj_small[j][ui] = 1;
                }
            }
            adj_small[ui][w] = 1;
            adj_small[w][ui] = 1;
        }
        cur_n = next_n;
    }

    graph_init(g, cur_n);
    for (uint32_t i = 0; i < cur_n; i++) {
        for (uint32_t j = i + 1; j < cur_n; j++) {
            if (adj_small[i][j]) graph_add_edge(g, i, j);
        }
    }

    /* Overlay small dense cliques & random edges so omega(G) > 2 while keeping Mycielski high chromatic bound */
    uint64_t rng = seed;
    for (uint32_t c = 0; c < extra_cliques; c++) {
        uint32_t sz = 4 + (uint32_t)(glorp_splitmix64(&rng) % 4ULL);
        uint32_t base = (uint32_t)(glorp_splitmix64(&rng) % cur_n);
        for (uint32_t i = 0; i < sz; i++) {
            for (uint32_t j = i + 1; j < sz; j++) {
                graph_add_edge(g, (base + i * 3) % cur_n, (base + j * 3) % cur_n);
            }
        }
    }
}
