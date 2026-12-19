#include "graph.h"
#include "glorp_shim.h"

// Classic 4-node Suurballe trap diamond:
// Shortest path 0->1->2->3 has cost 1+1+1=3, trapping greedy into cost 3 + 100 = 103.
// True edge-disjoint optimum: (0->1->3) + (0->2->3) = (1+10) + (10+1) = 22.
Graph *build_trap_diamond(void) {
    Graph *g = graph_create(4, 10);
    graph_add_edge(g, 0, 1, 1);
    graph_add_edge(g, 1, 2, 1);
    graph_add_edge(g, 2, 3, 1);
    graph_add_edge(g, 0, 2, 10);
    graph_add_edge(g, 1, 3, 10);
    graph_add_edge(g, 0, 3, 100);
    return g;
}

Graph *build_layered_mesh(int32_t layers, int32_t width, uint64_t seed) {
    uint64_t rng = seed;
    int32_t n = 2 + layers * width; // 0 = source, n-1 = sink
    int32_t max_e = 4 * width + layers * width * 8;
    Graph *g = graph_create(n, max_e);

    for (int32_t w = 0; w < width; w++) {
        int32_t c1 = 5 + (int32_t)(glorp_splitmix64(&rng) % 20);
        int32_t c2 = 5 + (int32_t)(glorp_splitmix64(&rng) % 20);
        graph_add_edge(g, 0, 1 + w, c1);
        graph_add_edge(g, 1 + (layers - 1) * width + w, n - 1, c2);
    }

    for (int32_t l = 0; l < layers; l++) {
        for (int32_t w = 0; w < width; w++) {
            int32_t u = 1 + l * width + w;
            if (w + 1 < width) {
                int32_t v = 1 + l * width + (w + 1);
                int32_t c = 4 + (int32_t)(glorp_splitmix64(&rng) % 15);
                graph_add_bidir(g, u, v, c);
            }
            if (l + 1 < layers) {
                for (int32_t dw = -1; dw <= 1; dw++) {
                    int32_t nw = w + dw;
                    if (nw >= 0 && nw < width) {
                        int32_t v = 1 + (l + 1) * width + nw;
                        int32_t c = 3 + (int32_t)(glorp_splitmix64(&rng) % 25);
                        graph_add_edge(g, u, v, c);
                    }
                }
            }
        }
    }

    return g;
}

Graph *build_fattree_core(int32_t k_pods, uint64_t seed) {
    uint64_t rng = seed;
    // Two-tier Clos-like topology with 2*k_pods edge switches, 2*k_pods agg switches, k_pods core switches
    int32_t n_edge = 2 * k_pods;
    int32_t n_agg = 2 * k_pods;
    int32_t n_core = k_pods;
    int32_t n = n_edge + n_agg + n_core;
    Graph *g = graph_create(n, n * 16);

    for (int32_t p = 0; p < k_pods; p++) {
        int32_t e0 = 2 * p;
        int32_t e1 = 2 * p + 1;
        int32_t a0 = n_edge + 2 * p;
        int32_t a1 = n_edge + 2 * p + 1;
        graph_add_bidir(g, e0, a0, 5 + (int32_t)(glorp_splitmix64(&rng) % 12));
        graph_add_bidir(g, e0, a1, 5 + (int32_t)(glorp_splitmix64(&rng) % 12));
        graph_add_bidir(g, e1, a0, 5 + (int32_t)(glorp_splitmix64(&rng) % 12));
        graph_add_bidir(g, e1, a1, 5 + (int32_t)(glorp_splitmix64(&rng) % 12));

        for (int32_t c = 0; c < n_core; c++) {
            int32_t cn = n_edge + n_agg + c;
            graph_add_bidir(g, a0, cn, 8 + (int32_t)(glorp_splitmix64(&rng) % 20));
            graph_add_bidir(g, a1, cn, 8 + (int32_t)(glorp_splitmix64(&rng) % 20));
        }
    }

    return g;
}

Graph *build_random_wan(int32_t n, int32_t m_bidir, uint64_t seed) {
    uint64_t rng = seed;
    Graph *g = graph_create(n, m_bidir * 2 + n * 4);

    // Two disjoint backbone cycles to guarantee 2-connectivity
    for (int32_t i = 0; i < n; i++) {
        int32_t w1 = 10 + (int32_t)(glorp_splitmix64(&rng) % 25);
        int32_t w2 = 15 + (int32_t)(glorp_splitmix64(&rng) % 30);
        graph_add_bidir(g, i, (i + 1) % n, w1);
        graph_add_bidir(g, i, (i + 2) % n, w2);
    }

    for (int32_t i = 0; i < m_bidir; i++) {
        int32_t u = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        int32_t v = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        if (u != v) {
            int32_t w = 4 + (int32_t)(glorp_splitmix64(&rng) % 40);
            graph_add_bidir(g, u, v, w);
        }
    }

    return g;
}
