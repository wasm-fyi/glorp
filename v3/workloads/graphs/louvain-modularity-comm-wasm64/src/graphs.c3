module graphs;

import types;
import hashmap;

fn void begin_graph(types::LouvainWorkspace* ws, int num_nodes) {
    ws.g_orig.num_nodes = num_nodes;
    ws.raw_edge_count = 0;
    hashmap::edge_map_clear(&ws.edge_map);
    for (int i = 0; i < num_nodes; i++) {
        ws.g_orig.self_loops[i] = 0.0;
        ws.g_orig.node_deg[i] = 0.0;
        ws.deg_scratch[i] = 0;
    }
}

fn void add_weighted_edge(types::LouvainWorkspace* ws, int u, int v, double w) @inline {
    int n = ws.g_orig.num_nodes;
    if (u < 0 || v < 0 || u >= n || v >= n || w <= 0.0) return;
    if (u == v) {
        ws.g_orig.self_loops[u] += 2.0 * w;
        return;
    }
    hashmap::edge_map_add(&ws.edge_map, u, v, w);
}

fn void finalize_graph(types::LouvainWorkspace* ws) {
    types::WeightedGraph* g = &ws.g_orig;
    int n = g.num_nodes;
    int e_cnt = ws.edge_map.used_count;

    for (int k = 0; k < e_cnt; k++) {
        int slot = ws.edge_map.used_slots[k];
        ulong key = ws.edge_map.keys[slot];
        int u = (int)(key >> 32);
        int v = (int)(key & 0xFFFFFFFF);
        ws.deg_scratch[u]++;
        ws.deg_scratch[v]++;
    }

    g.offsets[0] = 0;
    for (int i = 0; i < n; i++) {
        g.offsets[i + 1] = g.offsets[i] + ws.deg_scratch[i];
        ws.cursor_scratch[i] = g.offsets[i];
        g.node_deg[i] = g.self_loops[i];
    }
    g.num_dir_edges = g.offsets[n];

    for (int k = 0; k < e_cnt; k++) {
        int slot = ws.edge_map.used_slots[k];
        ulong key = ws.edge_map.keys[slot];
        double w = ws.edge_map.vals[slot];
        int u = (int)(key >> 32);
        int v = (int)(key & 0xFFFFFFFF);

        int pu = ws.cursor_scratch[u]++;
        g.targets[pu] = v;
        g.weights[pu] = w;
        g.node_deg[u] += w;

        int pv = ws.cursor_scratch[v]++;
        g.targets[pv] = u;
        g.weights[pv] = w;
        g.node_deg[v] += w;
    }

    double two_m = 0.0;
    for (int i = 0; i < n; i++) {
        two_m += g.node_deg[i];
    }
    g.total_weight_2m = two_m;
}

// ---------------------------------------------------------------------------
// 1. Canonical Zachary's Karate Club (exact 34 nodes, 78 undirected edges)
// ---------------------------------------------------------------------------
fn void build_karate_club(types::LouvainWorkspace* ws) {
    const int[156] EDGES = {
        1,0, 2,0, 2,1, 3,0, 3,1, 3,2, 4,0, 5,0, 6,0, 6,4, 6,5, 7,0, 7,1, 7,2, 7,3,
        8,0, 8,2, 9,2, 10,0, 10,4, 10,5, 11,0, 12,0, 12,3, 13,0, 13,1, 13,2, 13,3,
        16,5, 16,6, 17,0, 17,1, 19,0, 19,1, 21,0, 21,1, 25,23, 25,24, 27,2, 27,23,
        27,24, 28,2, 29,23, 29,26, 30,1, 30,8, 31,0, 31,24, 31,25, 31,28,
        32,2, 32,8, 32,14, 32,15, 32,18, 32,20, 32,22, 32,23, 32,29, 32,30, 32,31,
        33,8, 33,9, 33,13, 33,14, 33,15, 33,18, 33,19, 33,20, 33,22, 33,23, 33,26,
        33,27, 33,28, 33,29, 33,30, 33,31, 33,32
    };
    begin_graph(ws, 34);
    for (int i = 0; i < 78; i++) {
        add_weighted_edge(ws, EDGES[i * 2], EDGES[i * 2 + 1], 1.0);
    }
    finalize_graph(ws);
}

// ---------------------------------------------------------------------------
// 2. Hierarchical 2-Level Nested Stochastic Block Model (SBM)
//    macro_blocks * sub_per_macro * block_size nodes (e.g. 4 * 4 * 60 = 960)
//    Dense sub-blocks (w=3.0..5.0), medium macro-blocks (w=1.0..1.5), sparse global noise (w=0.4)
// ---------------------------------------------------------------------------
fn void build_hierarchical_sbm(
    types::LouvainWorkspace* ws,
    int macro_blocks,
    int sub_per_macro,
    int block_size,
    ulong seed
) {
    int total_subs = macro_blocks * sub_per_macro;
    int n = total_subs * block_size;
    begin_graph(ws, n);
    ulong rng = seed;

    // Dense intra-subblock edges
    for (int s = 0; s < total_subs; s++) {
        int base = s * block_size;
        // Connected backbone cycle inside each sub-block
        for (int i = 0; i < block_size; i++) {
            add_weighted_edge(ws, base + i, base + ((i + 1) % block_size), 4.0);
        }
        int intra_edges = block_size * 5;
        for (int e = 0; e < intra_edges; e++) {
            int a = (int)(types::splitmix64(&rng) % (ulong)block_size);
            int b = (int)(types::splitmix64(&rng) % (ulong)block_size);
            if (a != b) {
                double w = 2.0 + (double)(types::splitmix64(&rng) % 4);
                add_weighted_edge(ws, base + a, base + b, w);
            }
        }
    }

    // Medium intra-macroblock edges across sub-blocks of the same macro-cluster
    int macro_size = sub_per_macro * block_size;
    for (int m = 0; m < macro_blocks; m++) {
        int mbase = m * macro_size;
        int macro_edges = macro_size * 3;
        for (int e = 0; e < macro_edges; e++) {
            int a = (int)(types::splitmix64(&rng) % (ulong)macro_size);
            int b = (int)(types::splitmix64(&rng) % (ulong)macro_size);
            if ((a / block_size) != (b / block_size)) {
                double w = 0.8 + 0.2 * (double)(types::splitmix64(&rng) % 4);
                add_weighted_edge(ws, mbase + a, mbase + b, w);
            }
        }
    }

    // Sparse inter-macroblock background noise edges
    int noise_edges = n * 2;
    for (int e = 0; e < noise_edges; e++) {
        int u = (int)(types::splitmix64(&rng) % (ulong)n);
        int v = (int)(types::splitmix64(&rng) % (ulong)n);
        if ((u / macro_size) != (v / macro_size)) {
            add_weighted_edge(ws, u, v, 0.35);
        }
    }

    finalize_graph(ws);
}

// ---------------------------------------------------------------------------
// 3. Ring of Weighted Cliques + Chords (Resolution-Limit Benchmark)
// ---------------------------------------------------------------------------
fn void build_ring_of_cliques(
    types::LouvainWorkspace* ws,
    int num_cliques,
    int clique_size,
    ulong seed
) {
    int n = num_cliques * clique_size;
    begin_graph(ws, n);
    ulong rng = seed;

    for (int c = 0; c < num_cliques; c++) {
        int base = c * clique_size;
        for (int i = 0; i < clique_size; i++) {
            for (int j = i + 1; j < clique_size; j++) {
                double w = 1.5 + 0.5 * (double)((i + j + c) % 3);
                add_weighted_edge(ws, base + i, base + j, w);
            }
        }
        // Adjacent clique bridge edges
        int nxt = ((c + 1) % num_cliques) * clique_size;
        add_weighted_edge(ws, base + 0, nxt + 1, 2.0);
        add_weighted_edge(ws, base + 2, nxt + 3, 1.0);

        // Occasional long-range ring chord
        if ((c % 4) == 0) {
            int far = ((c + num_cliques / 2) % num_cliques) * clique_size;
            int u = base + (int)(types::splitmix64(&rng) % (ulong)clique_size);
            int v = far + (int)(types::splitmix64(&rng) % (ulong)clique_size);
            add_weighted_edge(ws, u, v, 0.75);
        }
    }

    finalize_graph(ws);
}

// ---------------------------------------------------------------------------
// 4. Heterogeneous LFR-like Power-Law Community Network
//    Varied community sizes (20..95) + preferential attachment within communities
// ---------------------------------------------------------------------------
fn void build_lfr_heterogeneous(types::LouvainWorkspace* ws, ulong seed) {
    const int NUM_COMMS = 20;
    const int[NUM_COMMS] SIZES = {
        95, 85, 78, 72, 68, 62, 58, 54, 50, 48,
        45, 42, 40, 38, 35, 33, 30, 27, 24, 20
    };
    int[NUM_COMMS + 1] offsets;
    offsets[0] = 0;
    for (int c = 0; c < NUM_COMMS; c++) {
        offsets[c + 1] = offsets[c] + SIZES[c];
    }
    int n = offsets[NUM_COMMS]; // 1004 nodes
    begin_graph(ws, n);
    ulong rng = seed;

    // Build power-law preferential-biased edges within each community
    for (int c = 0; c < NUM_COMMS; c++) {
        int base = offsets[c];
        int csize = SIZES[c];
        // Backbone + hub stars for power-law degree skew
        for (int i = 0; i < csize; i++) {
            add_weighted_edge(ws, base + i, base + ((i + 1) % csize), 2.5);
            if (i >= 3) {
                int hub = (int)(types::splitmix64(&rng) % 3);
                add_weighted_edge(ws, base + i, base + hub, 1.8);
            }
        }
        int extra = csize * 6;
        for (int e = 0; e < extra; e++) {
            // Bias toward lower indices inside community (hubs)
            int r1 = (int)(types::splitmix64(&rng) % (ulong)csize);
            int r2 = (int)(types::splitmix64(&rng) % (ulong)csize);
            int u = (r1 * r1) / csize;
            int v = r2;
            if (u != v) {
                double w = 1.0 + 0.25 * (double)(types::splitmix64(&rng) % 9);
                add_weighted_edge(ws, base + u, base + v, w);
            }
        }
    }

    // Inter-community mixing parameter mu ~ 0.20
    int cross_edges = n * 3;
    for (int e = 0; e < cross_edges; e++) {
        int u = (int)(types::splitmix64(&rng) % (ulong)n);
        int v = (int)(types::splitmix64(&rng) % (ulong)n);
        if (u != v) {
            double w = 0.5 + 0.25 * (double)(types::splitmix64(&rng) % 3);
            add_weighted_edge(ws, u, v, w);
        }
    }

    finalize_graph(ws);
}

// ---------------------------------------------------------------------------
// 5. Weighted Co-Authorship Hypergraph Projection (overlapping teams + bridges)
// ---------------------------------------------------------------------------
fn void build_coauthorship_network(
    types::LouvainWorkspace* ws,
    int num_nodes,
    int num_departments,
    int num_papers,
    ulong seed
) {
    begin_graph(ws, num_nodes);
    ulong rng = seed;
    int dept_sz = num_nodes / num_departments;

    int[8] authors;
    for (int p = 0; p < num_papers; p++) {
        int dept = (int)(types::splitmix64(&rng) % (ulong)num_departments);
        int base = dept * dept_sz;
        int dsize = (dept == num_departments - 1) ? (num_nodes - base) : dept_sz;
        int team_k = 3 + (int)(types::splitmix64(&rng) % 5); // 3..7 authors per paper

        for (int a = 0; a < team_k; a++) {
            // 85% within department, 15% interdisciplinary collaborator
            if ((types::splitmix64(&rng) % 20) < 17) {
                authors[a] = base + (int)(types::splitmix64(&rng) % (ulong)dsize);
            } else {
                authors[a] = (int)(types::splitmix64(&rng) % (ulong)num_nodes);
            }
        }

        // Newman fractional co-authorship weight: 1 / (k - 1)
        double frac_w = 1.0 / (double)(team_k - 1);
        for (int i = 0; i < team_k; i++) {
            for (int j = i + 1; j < team_k; j++) {
                if (authors[i] != authors[j]) {
                    add_weighted_edge(ws, authors[i], authors[j], frac_w);
                }
            }
        }
    }

    finalize_graph(ws);
}
