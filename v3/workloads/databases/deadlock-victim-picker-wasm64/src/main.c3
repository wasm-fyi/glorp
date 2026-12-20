module main;
import tarjan;
import deadlock;

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

fn ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

fn ulong benchmark() @export("benchmark") {
    ulong rng = 0xDEADBEEF2026CAFEUL;
    ulong h = 14695981039346656037UL;

    WaitForGraph g;
    ResolveStats stats;

    for (uint snap = 0; snap < 64; snap++) {
        usz n_tx = 24 + (usz)((snap * 7) % 40);
        deadlock::graph_init(&g, n_tx);

        for (usz i = 0; i < n_tx; i++) {
            ulong z = splitmix64(&rng);
            g.undo_bytes[i] = (uint)(64 + (z % 65536));
            g.locks_held[i] = (uint)(1 + ((z >> 16) % 12));
            g.start_ts[i] = (uint)(1000 + (uint)i * 17) + (uint)((z >> 24) % 9);
        }

        // Plant structured cycles, figure-8 nested SCCs, and acyclic chains
        if ((snap & 3) != 3) {
            // Cycle 1: 4-node cycle with tail feeding into it
            deadlock::graph_add_wait(&g, 0, 1);
            deadlock::graph_add_wait(&g, 1, 2);
            deadlock::graph_add_wait(&g, 2, 3);
            deadlock::graph_add_wait(&g, 3, 0);
            // Figure-8 secondary cycle sharing node 2
            deadlock::graph_add_wait(&g, 2, 4);
            deadlock::graph_add_wait(&g, 4, 5);
            deadlock::graph_add_wait(&g, 5, 2);
            // Acyclic tail waiting on node 0 (must NOT be aborted!)
            deadlock::graph_add_wait(&g, 6, 0);
            deadlock::graph_add_wait(&g, 7, 6);
        }

        // Additional pseudo-random wait-for edges
        usz extra_edges = n_tx * 2 + (usz)(snap % 16);
        for (usz e = 0; e < extra_edges; e++) {
            ulong z = splitmix64(&rng);
            usz u = (usz)(z % n_tx);
            usz v = (usz)((z >> 12) % n_tx);
            if (u != v || (snap % 11 == 0 && u == 8)) {
                deadlock::graph_add_wait(&g, u, v);
            }
        }

        if (!deadlock::resolve_deadlocks(&g, &stats)) {
            return 0xDEAD0001UL;
        }

        h = fnv_mix(h, (ulong)stats.victims_aborted);
        h = fnv_mix(h, stats.total_undo_bytes);
        h = fnv_mix(h, (ulong)stats.passes);
        h = fnv_mix(h, (ulong)stats.initial_cyclic_sccs);
        h = fnv_mix(h, (ulong)stats.remaining_edges);
        h = fnv_mix(h, stats.victim_digest);
    }

    return h;
}
