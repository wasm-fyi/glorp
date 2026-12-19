module main;
import graph;
import spfa;

Graph g_graph;
SpfaResult g_res;

fn bool verify_golden_arbitrage() {
    // 5-currency FX arbitrage loop: 0 -> 1 (5), 1 -> 2 (-8), 2 -> 3 (2), 3 -> 1 (-1) => cycle (1->2->3->1) weight = -7
    graph::graph_init(&g_graph, 5);
    graph::graph_add_edge(&g_graph, 0, 1, 5);
    graph::graph_add_edge(&g_graph, 1, 2, -8);
    graph::graph_add_edge(&g_graph, 2, 3, 2);
    graph::graph_add_edge(&g_graph, 3, 1, -1);
    graph::graph_add_edge(&g_graph, 2, 4, 4);
    graph::graph_build_csr(&g_graph);

    spfa::run_spfa_slf_lll(&g_graph, 0, &g_res);
    if (!g_res.has_neg_cycle || g_res.cycle_len != 3 || g_res.cycle_weight >= 0) {
        return false;
    }

    // Feasible shortest-path test with negative edges (no neg cycle)
    graph::graph_init(&g_graph, 6);
    graph::graph_add_edge(&g_graph, 0, 1, 6);
    graph::graph_add_edge(&g_graph, 0, 2, 7);
    graph::graph_add_edge(&g_graph, 1, 2, 8);
    graph::graph_add_edge(&g_graph, 1, 3, 5);
    graph::graph_add_edge(&g_graph, 1, 4, -4);
    graph::graph_add_edge(&g_graph, 2, 3, -3);
    graph::graph_add_edge(&g_graph, 2, 4, 9);
    graph::graph_add_edge(&g_graph, 3, 1, -2);
    graph::graph_add_edge(&g_graph, 4, 3, 7);
    graph::graph_add_edge(&g_graph, 4, 5, 2);
    graph::graph_add_edge(&g_graph, 3, 5, 5);
    graph::graph_build_csr(&g_graph);

    spfa::run_spfa_slf_lll(&g_graph, 0, &g_res);
    if (g_res.has_neg_cycle) return false;
    long[graph::MAX_V] bf_dist;
    if (spfa::verify_bellman_ford(&g_graph, 0, &bf_dist[0])) return false;
    for (int i = 0; i < 6; i++) {
        if (g_res.dist[i] != bf_dist[i]) return false;
    }
    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_golden_arbitrage()) {
        return 0xDEAD0001UL;
    }

    ulong checksum = graph::FNV_OFFSET;
    long[graph::MAX_V] bf_dist;

    for (int tc = 0; tc < 10; tc++) {
        int n = (tc < 4) ? 64 : ((tc < 8) ? 256 : 480);
        int deg = (tc & 1) == 0 ? 4 : 6;
        bool inject_neg = (tc % 3) == 1;
        ulong seed = 0x9E3779B97F4A7C15UL ^ ((ulong)tc * 0xBF58476D1CE4E5B9UL);

        graph::build_layered_test_graph(&g_graph, n, deg, seed, inject_neg);
        spfa::run_spfa_slf_lll(&g_graph, 0, &g_res);

        // Cross-check smaller instances against Bellman-Ford
        if (n <= 64) {
            bool bf_neg = spfa::verify_bellman_ford(&g_graph, 0, &bf_dist[0]);
            if (bf_neg != g_res.has_neg_cycle) {
                return 0xDEAD0002UL + (ulong)tc;
            }
            if (!bf_neg) {
                for (int i = 0; i < n; i++) {
                    if (g_res.dist[i] != bf_dist[i]) {
                        return 0xDEAD0020UL + (ulong)tc;
                    }
                }
            }
        }

        if (g_res.has_neg_cycle) {
            if (g_res.cycle_len <= 0 || g_res.cycle_weight >= 0) {
                return 0xDEAD0040UL + (ulong)tc;
            }
            checksum = graph::fnv1a_mix(checksum, (ulong)g_res.cycle_len);
            checksum = graph::fnv1a_mix(checksum, (ulong)g_res.cycle_weight);
            for (int i = 0; i < g_res.cycle_len; i++) {
                checksum = graph::fnv1a_mix(checksum, (ulong)g_res.cycle_verts[i]);
            }
        } else {
            for (int i = 0; i < n; i++) {
                checksum = graph::fnv1a_mix(checksum, (ulong)g_res.dist[i]);
            }
        }

        checksum = graph::fnv1a_mix(checksum, g_res.relaxations);
        checksum = graph::fnv1a_mix(checksum, g_res.lll_rotations);
        checksum = graph::fnv1a_mix(checksum, g_res.slf_front_pushes);
    }

    return checksum;
}
