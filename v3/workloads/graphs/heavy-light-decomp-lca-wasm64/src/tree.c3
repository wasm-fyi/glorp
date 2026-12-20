module tree;

const int MAX_N = 100000;
const int MAX_E = 200000;

struct TreeGraph {
    int n;
    int edge_cnt;
    int[MAX_N] head;
    int[MAX_E] to;
    int[MAX_E] nxt;
    long[MAX_N] init_val;
}

TreeGraph g_tree;

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn void tree_init(int n, ulong seed) {
    g_tree.n = n;
    g_tree.edge_cnt = 0;
    ulong st = seed;
    for (int i = 0; i < n; i++) {
        g_tree.head[i] = -1;
        long v = (long)(splitmix64(&st) % 2001) - 1000;
        g_tree.init_val[i] = v;
    }
}

fn void tree_add_edge(int u, int v) {
    int e1 = g_tree.edge_cnt++;
    g_tree.to[e1] = v;
    g_tree.nxt[e1] = g_tree.head[u];
    g_tree.head[u] = e1;

    int e2 = g_tree.edge_cnt++;
    g_tree.to[e2] = u;
    g_tree.nxt[e2] = g_tree.head[v];
    g_tree.head[v] = e2;
}

// Procedural arbitrary tree mixing long chains, star hubs, and random attachment
fn void build_mixed_100k_tree(int n, ulong seed) {
    tree_init(n, seed);
    ulong st = seed ^ 0xabcdef1234567890;

    for (int i = 1; i < n; i++) {
        ulong r = splitmix64(&st);
        int p = 0;
        int mode = (int)(r % 10);
        if (mode < 4) {
            // Caterpillar / deep chain extension
            int back = 1 + (int)((r >> 8) % 5);
            p = i - back;
            if (p < 0) p = 0;
        } else if (mode < 6) {
            // Star cluster around periodic hubs
            p = (i / 64) * 64;
            if (p >= i) p = i - 1;
        } else {
            // Random ancestor attachment
            p = (int)((r >> 16) % (ulong)i);
        }
        tree_add_edge(p, i);
    }
}
