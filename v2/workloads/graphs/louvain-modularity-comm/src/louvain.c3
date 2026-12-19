module louvain;

import types;
import hashmap;
import modularity;

// Copy graph struct fields cleanly without copying unused tail
fn void copy_graph(types::WeightedGraph* dst, types::WeightedGraph* src) {
    int n = src.num_nodes;
    int m = src.num_dir_edges;
    dst.num_nodes = n;
    dst.num_dir_edges = m;
    dst.total_weight_2m = src.total_weight_2m;
    for (int i = 0; i <= n; i++) dst.offsets[i] = src.offsets[i];
    for (int i = 0; i < n; i++) {
        dst.self_loops[i] = src.self_loops[i];
        dst.node_deg[i] = src.node_deg[i];
    }
    for (int e = 0; e < m; e++) {
        dst.targets[e] = src.targets[e];
        dst.weights[e] = src.weights[e];
    }
}

// Phase 1: Fast-Louvain Local Moving using active vertex queue & delta-Q hash map
fn bool louvain_phase1(
    types::LouvainWorkspace* ws,
    types::WeightedGraph* g,
    double gamma,
    ulong* rng,
    int* out_sweeps,
    ulong* out_moves
) {
    int n = g.num_nodes;
    double two_m = g.total_weight_2m;
    if (n <= 1 || two_m <= 0.0) {
        *out_sweeps = 0;
        *out_moves = 0;
        return false;
    }
    double inv_2m = 1.0 / two_m;

    // Initialize singleton communities
    modularity::simd_iota_i32(&ws.comm[0], n);
    modularity::simd_fill_i32(&ws.comm_size[0], n, 1);
    for (int i = 0; i < n; i++) {
        ws.sigma_tot[i] = g.node_deg[i];
        ws.sigma_in[i] = g.self_loops[i];
    }

    // Build deterministic Fisher-Yates shuffled initial queue of all vertices
    modularity::simd_iota_i32(&ws.order[0], n);
    for (int i = n - 1; i > 0; i--) {
        int j = (int)(types::splitmix64(rng) % (ulong)(i + 1));
        int tmp = ws.order[i];
        ws.order[i] = ws.order[j];
        ws.order[j] = tmp;
    }

    int q_head = 0;
    int q_tail = 0;
    int q_count = 0;
    for (int i = 0; i < n; i++) {
        int u = ws.order[i];
        ws.queue[q_tail] = u;
        q_tail = (q_tail + 1) % n;
        q_count++;
        ws.in_queue[u] = 1;
    }

    ulong total_moves = 0;
    int sweeps = 0;
    bool any_improved = false;
    ulong max_pops = (ulong)n * 24;
    ulong pops = 0;

    while (q_count > 0 && pops < max_pops) {
        int u = ws.queue[q_head];
        q_head = (q_head + 1) % n;
        q_count--;
        ws.in_queue[u] = 0;
        pops++;
        if ((pops % (ulong)n) == 0) sweeps++;

        int old_c = ws.comm[u];
        double k_u = g.node_deg[u];
        double self_u = g.self_loops[u];

        // Accumulate neighbor community edge weights k_{u, in}(c) in O(deg(u))
        hashmap::nb_map_clear(&ws.nb_map);
        int start = g.offsets[u];
        int end = g.offsets[u + 1];
        for (int e = start; e < end; e++) {
            int nb = g.targets[e];
            int nc = ws.comm[nb];
            hashmap::nb_map_add(&ws.nb_map, nc, g.weights[e]);
        }

        double k_u_old = hashmap::nb_map_get(&ws.nb_map, old_c);

        // Temporarily remove u from old_c
        ws.sigma_tot[old_c] -= k_u;
        ws.sigma_in[old_c] -= (2.0 * k_u_old + self_u);
        ws.comm_size[old_c]--;

        // Baseline score of returning u to old_c
        double gamma_ku_inv2m = gamma * k_u * inv_2m;
        double old_score = k_u_old - gamma_ku_inv2m * ws.sigma_tot[old_c];
        double best_score = old_score;
        int best_c = old_c;
        double best_k_in = k_u_old;

        // Evaluate all touched neighboring communities
        int t_cnt = ws.nb_map.touched_count;
        for (int t = 0; t < t_cnt; t++) {
            int cand_c = ws.nb_map.touched[t];
            if (cand_c == old_c) continue;
            double k_in = hashmap::nb_map_get(&ws.nb_map, cand_c);
            double cand_score = k_in - gamma_ku_inv2m * ws.sigma_tot[cand_c];
            double diff = cand_score - best_score;
            if (diff > 1e-12 || (types::abs_f64(diff) <= 1e-12 && cand_c < best_c && cand_score > old_score + 1e-12)) {
                best_score = cand_score;
                best_c = cand_c;
                best_k_in = k_in;
            }
        }

        // Insert u into best_c
        ws.comm[u] = best_c;
        ws.sigma_tot[best_c] += k_u;
        ws.sigma_in[best_c] += (2.0 * best_k_in + self_u);
        ws.comm_size[best_c]++;

        if (best_c != old_c) {
            total_moves++;
            any_improved = true;
            // Enqueue all neighbors of u not already in best_c
            for (int e = start; e < end; e++) {
                int nb = g.targets[e];
                if (ws.comm[nb] != best_c && ws.in_queue[nb] == 0) {
                    ws.queue[q_tail] = nb;
                    q_tail = (q_tail + 1) % n;
                    q_count++;
                    ws.in_queue[nb] = 1;
                }
            }
        }
    }

    if (sweeps == 0 && pops > 0) sweeps = 1;
    *out_sweeps = sweeps;
    *out_moves = total_moves;
    return any_improved;
}

// Phase 2: Compact active community IDs, update global dendrogram mapping,
// and build coarsened weighted supergraph `dst_g` preserving exact 2m and modularity.
fn int louvain_coarsen(
    types::LouvainWorkspace* ws,
    types::WeightedGraph* src_g,
    types::WeightedGraph* dst_g,
    int orig_n
) {
    int n = src_g.num_nodes;
    modularity::simd_fill_i32(&ws.renum[0], n, -1);

    int next_id = 0;
    for (int i = 0; i < n; i++) {
        int c = ws.comm[i];
        if (ws.renum[c] < 0) {
            ws.renum[c] = next_id++;
        }
    }

    // Compose dendrogram mapping onto original graph vertices
    for (int v = 0; v < orig_n; v++) {
        int cur_super = ws.global_comm[v];
        ws.global_comm[v] = ws.renum[ws.comm[cur_super]];
    }

    // Remap current-level comm[] to compact [0..next_id-1]
    for (int i = 0; i < n; i++) {
        ws.comm[i] = ws.renum[ws.comm[i]];
    }

    // Initialize coarsened supergraph nodes & self-loops
    int nc = next_id;
    dst_g.num_nodes = nc;
    dst_g.total_weight_2m = src_g.total_weight_2m;
    for (int c = 0; c < nc; c++) {
        dst_g.self_loops[c] = 0.0;
        dst_g.node_deg[c] = 0.0;
        ws.deg_scratch[c] = 0;
    }

    // Aggregate intra-community edges into supernode self-loops and inter-community
    // edges into EdgeAggMap
    hashmap::edge_map_clear(&ws.edge_map);
    for (int u = 0; u < n; u++) {
        int cu = ws.comm[u];
        dst_g.self_loops[cu] += src_g.self_loops[u];
        int start = src_g.offsets[u];
        int end = src_g.offsets[u + 1];
        for (int e = start; e < end; e++) {
            int v = src_g.targets[e];
            double w = src_g.weights[e];
            int cv = ws.comm[v];
            if (cu == cv) {
                // Both directed edges (u->v) and (v->u) accumulate into self_loops[cu]
                dst_g.self_loops[cu] += w;
            } else if (u < v) {
                // Add each undirected inter-community edge once to the hash aggregator
                hashmap::edge_map_add(&ws.edge_map, cu, cv, w);
            }
        }
    }

    // Build CSR offsets for the coarsened supergraph
    int e_cnt = ws.edge_map.used_count;
    for (int k = 0; k < e_cnt; k++) {
        int slot = ws.edge_map.used_slots[k];
        ulong key = ws.edge_map.keys[slot];
        int cu = (int)(key >> 32);
        int cv = (int)(key & 0xFFFFFFFF);
        ws.deg_scratch[cu]++;
        ws.deg_scratch[cv]++;
    }

    dst_g.offsets[0] = 0;
    for (int c = 0; c < nc; c++) {
        dst_g.offsets[c + 1] = dst_g.offsets[c] + ws.deg_scratch[c];
        ws.cursor_scratch[c] = dst_g.offsets[c];
        dst_g.node_deg[c] = dst_g.self_loops[c];
    }
    dst_g.num_dir_edges = dst_g.offsets[nc];

    for (int k = 0; k < e_cnt; k++) {
        int slot = ws.edge_map.used_slots[k];
        ulong key = ws.edge_map.keys[slot];
        double w = ws.edge_map.vals[slot];
        int cu = (int)(key >> 32);
        int cv = (int)(key & 0xFFFFFFFF);

        int pu = ws.cursor_scratch[cu]++;
        dst_g.targets[pu] = cv;
        dst_g.weights[pu] = w;
        dst_g.node_deg[cu] += w;

        int pv = ws.cursor_scratch[cv]++;
        dst_g.targets[pv] = cu;
        dst_g.weights[pv] = w;
        dst_g.node_deg[cv] += w;
    }

    return nc;
}

// Top-level multi-level Louvain hierarchical modularity clustering driver
fn void louvain_run(
    types::LouvainWorkspace* ws,
    double gamma,
    ulong seed,
    types::LouvainResult* out_res
) {
    int orig_n = ws.g_orig.num_nodes;
    modularity::simd_iota_i32(&ws.global_comm[0], orig_n);
    copy_graph(&ws.g_a, &ws.g_orig);

    types::WeightedGraph* cur_g = &ws.g_a;
    types::WeightedGraph* nxt_g = &ws.g_b;

    ulong rng = seed;
    double prev_q = -1.0;
    int level = 0;
    ulong total_moves = 0;
    int final_comms = orig_n;

    while (level < types::MAX_LEVELS) {
        int sweeps = 0;
        ulong moves = 0;
        bool improved = louvain_phase1(ws, cur_g, gamma, &rng, &sweeps, &moves);
        total_moves += moves;

        double q = modularity::compute_modularity_simd(ws, cur_g.num_nodes, cur_g.total_weight_2m, gamma);
        if (!improved && level > 0) {
            break;
        }
        if (level > 0 && q <= prev_q + 1e-7) {
            break;
        }

        int nodes_in = cur_g.num_nodes;
        int comms_out = louvain_coarsen(ws, cur_g, nxt_g, orig_n);
        final_comms = comms_out;

        out_res.levels[level].nodes_in = nodes_in;
        out_res.levels[level].comms_out = comms_out;
        out_res.levels[level].sweeps = sweeps;
        out_res.levels[level].moves = moves;
        out_res.levels[level].modularity = q;
        level++;
        prev_q = q;

        // Stop if no further coarsening occurred
        if (comms_out >= nodes_in || comms_out <= 1) {
            break;
        }

        // Swap ping-pong supergraphs
        types::WeightedGraph* tmp = cur_g;
        cur_g = nxt_g;
        nxt_g = tmp;
    }

    bool weight_ok = false;
    double verified_q = modularity::verify_modularity_direct(ws, &ws.g_orig, final_comms, gamma, &weight_ok);

    out_res.num_levels = level;
    out_res.final_comms = final_comms;
    out_res.final_modularity = prev_q;
    out_res.verified_modularity = verified_q;
    out_res.total_moves = total_moves;
    out_res.conservation_ok = weight_ok && (types::abs_f64(prev_q - verified_q) <= 1e-7);
}
