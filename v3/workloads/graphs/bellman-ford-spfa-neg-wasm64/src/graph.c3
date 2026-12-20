module graph;

const int MAX_V = 512;
const int MAX_E = 3072;
const long INF_DIST = 0x3FFFFFFFFFFFFFFFL;
const ulong FNV_OFFSET = 14695981039346656037UL;

struct Edge {
    int u;
    int v;
    long w;
}

struct Graph {
    int n;
    int m;
    int[MAX_V + 1] head;
    int[MAX_E] to;
    long[MAX_E] weight;
    Edge[MAX_E] raw_edges;
}

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

fn ulong fnv1a_mix(ulong h, ulong v) @inline {
    ulong acc = h;
    for (int s = 0; s < 64; s += 8) {
        acc ^= (v >> s) & 0xFFUL;
        acc *= 1099511628211UL;
    }
    return acc;
}

fn void graph_init(Graph* g, int n) {
    g.n = n;
    g.m = 0;
}

fn void graph_add_edge(Graph* g, int u, int v, long w) {
    if (g.m >= MAX_E || u < 0 || u >= g.n || v < 0 || v >= g.n) return;
    g.raw_edges[g.m].u = u;
    g.raw_edges[g.m].v = v;
    g.raw_edges[g.m].w = w;
    g.m++;
}

fn void graph_build_csr(Graph* g) {
    int[MAX_V] deg;
    for (int i = 0; i <= g.n; i++) {
        g.head[i] = 0;
        if (i < g.n) deg[i] = 0;
    }
    for (int i = 0; i < g.m; i++) {
        deg[g.raw_edges[i].u]++;
    }
    for (int i = 0; i < g.n; i++) {
        g.head[i + 1] = g.head[i] + deg[i];
    }
    int[MAX_V] cursor;
    for (int i = 0; i < g.n; i++) {
        cursor[i] = g.head[i];
    }
    for (int i = 0; i < g.m; i++) {
        int u = g.raw_edges[i].u;
        int pos = cursor[u]++;
        g.to[pos] = g.raw_edges[i].v;
        g.weight[pos] = g.raw_edges[i].w;
    }
}

fn void build_layered_test_graph(Graph* g, int n, int avg_deg, ulong seed, bool inject_neg_cycle) {
    graph_init(g, n);
    ulong rng = seed;

    // Assign hidden potential phi[v] so forward/backward reweighted edges remain feasible unless neg cycle injected
    long[MAX_V] phi;
    for (int i = 0; i < n; i++) {
        phi[i] = (long)(splitmix64(&rng) % 401UL) - 200L;
    }

    // Guaranteed spanning spine from 0
    for (int i = 0; i + 1 < n; i++) {
        long base_w = (long)(splitmix64(&rng) % 40UL) + 5L;
        graph_add_edge(g, i, i + 1, base_w + phi[i] - phi[i + 1]);
    }

    int target_m = n * avg_deg;
    if (target_m > MAX_E - 16) target_m = MAX_E - 16;

    while (g.m < target_m) {
        int u = (int)(splitmix64(&rng) % (ulong)n);
        int v = (int)(splitmix64(&rng) % (ulong)n);
        if (u == v) continue;
        long base_w = (long)(splitmix64(&rng) % 90UL) + 1L;
        long w = base_w + phi[u] - phi[v];
        graph_add_edge(g, u, v, w);
    }

    if (inject_neg_cycle && n >= 12) {
        int c0 = n / 3;
        int c1 = (n * 2) / 3;
        int c2 = (n * 5) / 6;
        int c3 = n / 2;
        graph_add_edge(g, 0, c0, 3L);
        graph_add_edge(g, c0, c1, 10L);
        graph_add_edge(g, c1, c2, -25L);
        graph_add_edge(g, c2, c3, 5L);
        graph_add_edge(g, c3, c0, 2L); // net cycle weight = 10 - 25 + 5 + 2 = -8 < 0
    }

    graph_build_csr(g);
}
