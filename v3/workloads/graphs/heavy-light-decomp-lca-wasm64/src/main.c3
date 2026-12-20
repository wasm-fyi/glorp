module main;

import tree;
import hld;

fn bool verify_small_tree() {
    const int N = 64;
    tree::build_mixed_100k_tree(N, 0x1122334455667788);
    hld::hld_build(0);

    long[N] ref_val;
    for (int i = 0; i < N; i++) {
        ref_val[i] = tree::g_tree.init_val[i];
    }

    ulong st = 0x99aabbccddeeff00;
    for (int op = 0; op < 80; op++) {
        int u = (int)(tree::splitmix64(&st) % N);
        int v = (int)(tree::splitmix64(&st) % N);
        int kind = (int)(tree::splitmix64(&st) % 3);

        // Compute brute-force LCA and path stats
        int a = u;
        int b = v;
        while (hld::g_hld.depth[a] > hld::g_hld.depth[b]) a = hld::g_hld.parent[a];
        while (hld::g_hld.depth[b] > hld::g_hld.depth[a]) b = hld::g_hld.parent[b];
        while (a != b) {
            a = hld::g_hld.parent[a];
            b = hld::g_hld.parent[b];
        }
        int ref_lca = a;
        if (hld::hld_lca(u, v) != ref_lca) return false;

        if (kind == 0) {
            long delta = (long)(tree::splitmix64(&st) % 201) - 100;
            hld::hld_path_add(u, v, delta);
            int x = u;
            while (x != ref_lca) { ref_val[x] += delta; x = hld::g_hld.parent[x]; }
            int y = v;
            while (y != ref_lca) { ref_val[y] += delta; y = hld::g_hld.parent[y]; }
            ref_val[ref_lca] += delta;
        } else {
            long ref_sum = ref_val[ref_lca];
            long ref_max = ref_val[ref_lca];
            int x = u;
            while (x != ref_lca) {
                ref_sum += ref_val[x];
                if (ref_val[x] > ref_max) ref_max = ref_val[x];
                x = hld::g_hld.parent[x];
            }
            int y = v;
            while (y != ref_lca) {
                ref_sum += ref_val[y];
                if (ref_val[y] > ref_max) ref_max = ref_val[y];
                y = hld::g_hld.parent[y];
            }
            if (hld::hld_path_sum(u, v) != ref_sum) return false;
            if (hld::hld_path_max(u, v) != ref_max) return false;
        }
    }
    return true;
}

fn ulong run_large_workload(int n, int num_ops, ulong seed) {
    tree::build_mixed_100k_tree(n, seed);
    hld::hld_build(0);

    ulong st = seed ^ 0x55aa55aa55aa55aa;
    ulong h = 14695981039346656037;

    for (int op = 0; op < num_ops; op++) {
        int u = (int)(tree::splitmix64(&st) % (ulong)n);
        int v = (int)(tree::splitmix64(&st) % (ulong)n);
        int kind = op & 3;
        if (kind == 0) {
            long delta = (long)(tree::splitmix64(&st) % 1025) - 512;
            hld::hld_path_add(u, v, delta);
        } else if (kind == 1) {
            long s = hld::hld_path_sum(u, v);
            h = tree::fnv_mix(h, (ulong)s);
        } else if (kind == 2) {
            long m = hld::hld_path_max(u, v);
            h = tree::fnv_mix(h, (ulong)m);
        } else {
            int l = hld::hld_lca(u, v);
            h = tree::fnv_mix(h, (ulong)l);
        }
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_small_tree()) {
        return 0xDEAD0001;
    }

    ulong h1 = run_large_workload(100000, 40000, 0x13572468ace01357);
    ulong h2 = run_large_workload(65536, 25000, 0x24681357bdf12468);
    return tree::fnv_mix(h1, h2);
}
