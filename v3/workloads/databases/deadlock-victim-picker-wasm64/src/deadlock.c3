module deadlock;
import tarjan;

struct ResolveStats {
    uint victims_aborted;
    ulong total_undo_bytes;
    uint passes;
    uint initial_cyclic_sccs;
    uint remaining_edges;
    ulong victim_digest;
}

fn void graph_init(WaitForGraph* g, usz n) {
    g.num_tx = n;
    for (usz i = 0; i < tarjan::MAX_TX; i++) {
        g.wait_mask[i] = 0;
        g.active[i] = i < n;
        g.undo_bytes[i] = 0;
        g.locks_held[i] = 0;
        g.start_ts[i] = 0;
    }
}

fn void graph_add_wait(WaitForGraph* g, usz waiter, usz holder) {
    if (waiter < g.num_tx && holder < g.num_tx) {
        g.wait_mask[waiter] |= (1UL << holder);
    }
}

fn void graph_abort_tx(WaitForGraph* g, usz victim) {
    g.active[victim] = false;
    g.wait_mask[victim] = 0;
    ulong clear_mask = ~(1UL << victim);
    for (usz i = 0; i < g.num_tx; i++) {
        g.wait_mask[i] &= clear_mask;
    }
}

fn bool tx_is_cheaper(WaitForGraph* g, usz a, usz b) {
    if (g.undo_bytes[a] != g.undo_bytes[b]) {
        return g.undo_bytes[a] < g.undo_bytes[b];
    }
    if (g.locks_held[a] != g.locks_held[b]) {
        return g.locks_held[a] < g.locks_held[b];
    }
    if (g.start_ts[a] != g.start_ts[b]) {
        return g.start_ts[a] > g.start_ts[b]; // youngest tx preferred on tie
    }
    return a < b;
}

fn bool resolve_deadlocks(WaitForGraph* g, ResolveStats* stats) {
    stats.victims_aborted = 0;
    stats.total_undo_bytes = 0;
    stats.passes = 0;
    stats.initial_cyclic_sccs = 0;
    stats.remaining_edges = 0;
    stats.victim_digest = 14695981039346656037UL;

    SccResult scc;
    while (true) {
        tarjan::find_sccs(g, &scc);
        if (stats.passes == 0) {
            stats.initial_cyclic_sccs = scc.cyclic_scc_count;
        }
        if (scc.cyclic_scc_count == 0) {
            break;
        }
        stats.passes++;

        // For each cyclic SCC, select the lowest undo-cost victim
        for (uint sid = 0; sid < scc.scc_count; sid++) {
            if (!scc.scc_is_cycle[sid]) continue;

            int best = -1;
            for (usz v = 0; v < g.num_tx; v++) {
                if (!g.active[v] || scc.scc_id[v] != (int)sid) continue;
                if (best < 0 || tx_is_cheaper(g, v, (usz)best)) {
                    best = (int)v;
                }
            }

            if (best < 0) return false;

            usz victim = (usz)best;
            stats.victims_aborted++;
            stats.total_undo_bytes += (ulong)g.undo_bytes[victim];
            stats.victim_digest ^= ((ulong)victim << 32) | (ulong)g.undo_bytes[victim];
            stats.victim_digest *= 1099511628211UL;

            graph_abort_tx(g, victim);
        }
    }

    // Verify graph is strictly acyclic now
    tarjan::find_sccs(g, &scc);
    if (scc.cyclic_scc_count != 0) return false;

    for (usz i = 0; i < g.num_tx; i++) {
        if (!g.active[i]) continue;
        ulong m = g.wait_mask[i];
        for (usz j = 0; j < g.num_tx; j++) {
            if ((m & (1UL << j)) != 0 && g.active[j]) {
                stats.remaining_edges++;
            }
        }
    }
    return true;
}
