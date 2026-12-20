module main;

import types;
import hashmap;
import modularity;
import louvain;
import graphs;

types::LouvainWorkspace g_ws;

// Canonicalize community partition (assign 0,1,2,... by first appearance) and hash
// together with hierarchical level telemetry and quantized modularity.
fn ulong hash_louvain_result(
    ulong acc,
    int case_id,
    types::LouvainWorkspace* ws,
    types::LouvainResult* res
) {
    int n = ws.g_orig.num_nodes;
    modularity::simd_fill_i32(&ws.canon_map[0], res.final_comms, -1);

    int next_label = 0;
    ulong h = acc;
    h = types::mix64(h, (ulong)case_id);
    h = types::mix64(h, (ulong)n);
    h = types::mix64(h, (ulong)ws.g_orig.num_dir_edges);
    h = types::mix64(h, (ulong)res.num_levels);
    h = types::mix64(h, (ulong)res.final_comms);
    h = types::mix64(h, res.total_moves);
    h = types::mix64(h, (ulong)types::round_i64(res.final_modularity * 1000000.0));
    h = types::mix64(h, (ulong)types::round_i64(res.verified_modularity * 1000000.0));

    for (int l = 0; l < res.num_levels; l++) {
        h = types::mix64(h, (ulong)res.levels[l].nodes_in);
        h = types::mix64(h, (ulong)res.levels[l].comms_out);
        h = types::mix64(h, res.levels[l].moves);
        h = types::mix64(h, (ulong)types::round_i64(res.levels[l].modularity * 1000000.0));
    }

    for (int v = 0; v < n; v++) {
        int raw_c = ws.global_comm[v];
        int canon = ws.canon_map[raw_c];
        if (canon < 0) {
            canon = next_label++;
            ws.canon_map[raw_c] = canon;
        }
        h = types::mix64(h, (ulong)canon);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    // Clean deterministic reset on every invocation
    hashmap::nb_map_hard_reset(&g_ws.nb_map);
    hashmap::edge_map_hard_reset(&g_ws.edge_map);

    ulong checksum = 0xcbf29ce484222325;
    types::LouvainResult res;

    // Case 0: Canonical Zachary's Karate Club self-check (34 nodes, 78 edges)
    // Louvain must achieve Q > 0.41 and exact conservation |Q - Q_direct| < 1e-7
    graphs::build_karate_club(&g_ws);
    louvain::louvain_run(&g_ws, 1.0, 0x1111222233334444, &res);
    if (!res.conservation_ok || res.verified_modularity < 0.40) {
        return 0xDEAD000000000000;
    }
    checksum = hash_louvain_result(checksum, 0, &g_ws, &res);

    // Case 1: Hierarchical 2-Level Nested SBM (4 macro x 4 sub x 75 = 1200 nodes) at gamma = 1.0
    graphs::build_hierarchical_sbm(&g_ws, 4, 4, 75, 0x2468ace013579bdf);
    louvain::louvain_run(&g_ws, 1.0, 0x9e3779b97f4a7c15, &res);
    if (!res.conservation_ok || res.verified_modularity < 0.50) {
        return 0xDEAD000000000001;
    }
    checksum = hash_louvain_result(checksum, 1, &g_ws, &res);

    // Case 2: Same Hierarchical SBM at high resolution gamma = 2.2 (resolves sub-communities)
    louvain::louvain_run(&g_ws, 2.2, 0xbf58476d1ce4e5b9, &res);
    if (!res.conservation_ok) {
        return 0xDEAD000000000002;
    }
    checksum = hash_louvain_result(checksum, 2, &g_ws, &res);

    // Case 3: Ring of 40 Weighted Cliques (40 x 24 = 960 nodes) at gamma = 1.0
    graphs::build_ring_of_cliques(&g_ws, 40, 24, 0x3141592653589793);
    louvain::louvain_run(&g_ws, 1.0, 0x517cc1b727220a95, &res);
    if (!res.conservation_ok || res.verified_modularity < 0.85) {
        return 0xDEAD000000000003;
    }
    checksum = hash_louvain_result(checksum, 3, &g_ws, &res);

    // Case 4: Same Ring of Cliques at gamma = 1.75 (breaks resolution limit)
    louvain::louvain_run(&g_ws, 1.75, 0x2718281828459045, &res);
    if (!res.conservation_ok) {
        return 0xDEAD000000000004;
    }
    checksum = hash_louvain_result(checksum, 4, &g_ws, &res);

    // Case 5: Heterogeneous LFR-style Power-Law Community Network (1004 nodes) at gamma = 1.0
    graphs::build_lfr_heterogeneous(&g_ws, 0xabcdef0123456789);
    louvain::louvain_run(&g_ws, 1.0, 0xfedcba9876543210, &res);
    if (!res.conservation_ok || res.verified_modularity < 0.55) {
        return 0xDEAD000000000005;
    }
    checksum = hash_louvain_result(checksum, 5, &g_ws, &res);

    // Case 6: Scientific Co-Authorship Hypergraph Projection (1280 nodes, 16 depts, 2800 papers)
    graphs::build_coauthorship_network(&g_ws, 1280, 16, 2800, 0x0123456789abcdef);
    louvain::louvain_run(&g_ws, 1.0, 0xdeadbeefcafebabe, &res);
    if (!res.conservation_ok || res.verified_modularity < 0.50) {
        return 0xDEAD000000000006;
    }
    checksum = hash_louvain_result(checksum, 6, &g_ws, &res);

    // Case 7: Co-Authorship Network at coarse resolution gamma = 0.75
    louvain::louvain_run(&g_ws, 0.75, 0xa5a5a5a55a5a5a5a, &res);
    if (!res.conservation_ok) {
        return 0xDEAD000000000007;
    }
    checksum = hash_louvain_result(checksum, 7, &g_ws, &res);

    return checksum;
}
