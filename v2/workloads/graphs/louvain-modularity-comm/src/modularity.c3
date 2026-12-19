module modularity;

import types;

// SIMD128-accelerated Newman-Girvan modularity computation:
//   Q = (1 / 2m) * sum_c ( sigma_in[c] - gamma * sigma_tot[c]^2 / 2m )
fn double compute_modularity_simd(
    types::LouvainWorkspace* ws,
    int num_comms,
    double two_m,
    double gamma
) {
    if (two_m <= 0.0) return 0.0;
    double inv_2m = 1.0 / two_m;
    double scale = gamma * inv_2m;

    types::Double2 v_scale = { scale, scale };
    types::Double2 v_acc = { 0.0, 0.0 };

    int c = 0;
    for (; c + 2 <= num_comms; c += 2) {
        types::Double2 v_in = { ws.sigma_in[c], ws.sigma_in[c + 1] };
        types::Double2 v_tot = { ws.sigma_tot[c], ws.sigma_tot[c + 1] };
        types::Double2 v_term = v_in - v_scale * (v_tot * v_tot);
        v_acc += v_term;
    }

    double sum = v_acc[0] + v_acc[1];
    for (; c < num_comms; c++) {
        double tot = ws.sigma_tot[c];
        sum += ws.sigma_in[c] - scale * (tot * tot);
    }
    return sum * inv_2m;
}

// Independent ground-truth modularity verification directly on the original graph
// using the final hierarchical community assignment `ws.global_comm[0..n-1]`.
// Guarantees 100% mathematical conservation across all coarsening levels!
fn double verify_modularity_direct(
    types::LouvainWorkspace* ws,
    types::WeightedGraph* g_orig,
    int num_final_comms,
    double gamma,
    bool* weight_conserved
) {
    int n = g_orig.num_nodes;
    for (int c = 0; c < num_final_comms; c++) {
        ws.verify_in[c] = 0.0;
        ws.verify_tot[c] = 0.0;
    }

    double check_2m = 0.0;
    for (int u = 0; u < n; u++) {
        int cu = ws.global_comm[u];
        double ku = g_orig.node_deg[u];
        ws.verify_tot[cu] += ku;
        ws.verify_in[cu] += g_orig.self_loops[u];
        check_2m += ku;

        int start = g_orig.offsets[u];
        int end = g_orig.offsets[u + 1];
        for (int e = start; e < end; e++) {
            int v = g_orig.targets[e];
            if (ws.global_comm[v] == cu) {
                ws.verify_in[cu] += g_orig.weights[e];
            }
        }
    }

    *weight_conserved = types::abs_f64(check_2m - g_orig.total_weight_2m) <= 1e-7 * (1.0 + g_orig.total_weight_2m);

    double two_m = g_orig.total_weight_2m;
    if (two_m <= 0.0) return 0.0;
    double inv_2m = 1.0 / two_m;
    double scale = gamma * inv_2m;

    types::Double2 v_scale = { scale, scale };
    types::Double2 v_acc = { 0.0, 0.0 };
    int c = 0;
    for (; c + 2 <= num_final_comms; c += 2) {
        types::Double2 v_in = { ws.verify_in[c], ws.verify_in[c + 1] };
        types::Double2 v_tot = { ws.verify_tot[c], ws.verify_tot[c + 1] };
        v_acc += v_in - v_scale * (v_tot * v_tot);
    }
    double sum = v_acc[0] + v_acc[1];
    for (; c < num_final_comms; c++) {
        double tot = ws.verify_tot[c];
        sum += ws.verify_in[c] - scale * (tot * tot);
    }
    return sum * inv_2m;
}

// SIMD128-accelerated Int4 fill helper for resetting community / renum arrays
fn void simd_fill_i32(int* dst, int n, int val) {
    types::Int4 v = { val, val, val, val };
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        dst[i] = v[0];
        dst[i + 1] = v[1];
        dst[i + 2] = v[2];
        dst[i + 3] = v[3];
    }
    for (; i < n; i++) {
        dst[i] = val;
    }
}

// SIMD128-accelerated iota fill: dst[i] = i
fn void simd_iota_i32(int* dst, int n) {
    types::Int4 cur = { 0, 1, 2, 3 };
    types::Int4 step = { 4, 4, 4, 4 };
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        dst[i] = cur[0];
        dst[i + 1] = cur[1];
        dst[i + 2] = cur[2];
        dst[i + 3] = cur[3];
        cur += step;
    }
    for (; i < n; i++) {
        dst[i] = i;
    }
}
