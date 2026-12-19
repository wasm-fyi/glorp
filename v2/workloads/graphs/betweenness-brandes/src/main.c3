module main;
import brandes;

Graph g_graph;
BrandesWorkspace g_ws;
int[brandes::MAX_M] g_u;
int[brandes::MAX_M] g_v;
int[brandes::MAX_M] g_w;

fn void build_community_graph(int n, ulong seed, bool weighted)
{
    int m = 0;
    int[brandes::MAX_N] deg;
    for (int i = 0; i < n; i++) deg[i] = 0;

    // 4-community Watts-Strogatz ring + inter-community bridges
    for (int i = 0; i < n; i++)
    {
        int next1 = (i + 1) % n;
        int next2 = (i + 2) % n;
        if (m + 2 < brandes::MAX_M)
        {
            g_u[m] = i;
            g_v[m] = next1;
            g_w[m] = weighted ? (int)(10 + ((i * 7) % 23)) : 1;
            m++;
            g_u[m] = i;
            g_v[m] = next2;
            g_w[m] = weighted ? (int)(14 + ((i * 11) % 19)) : 1;
            m++;
        }
    }

    // Intra-cluster chords & deterministic hub bridges
    ulong rng = seed;
    int clusters = 4;
    int csize = n / clusters;
    for (int c = 0; c < clusters; c++)
    {
        int base = c * csize;
        for (int k = 0; k < 28 && m < brandes::MAX_M; k++)
        {
            rng = brandes::splitmix64(rng);
            int a = base + (int)(rng % (ulong)csize);
            rng = brandes::splitmix64(rng);
            int b = base + (int)(rng % (ulong)csize);
            if (a == b) continue;
            bool dup = false;
            for (int e = 0; e < m; e++)
            {
                if ((g_u[e] == a && g_v[e] == b) || (g_u[e] == b && g_v[e] == a))
                {
                    dup = true;
                    break;
                }
            }
            if (!dup)
            {
                rng = brandes::splitmix64(rng);
                g_u[m] = a;
                g_v[m] = b;
                g_w[m] = weighted ? (int)(8 + (rng % 30UL)) : 1;
                m++;
            }
        }
        // Inter-cluster bottleneck bridge to next cluster
        if (m < brandes::MAX_M)
        {
            int next_base = ((c + 1) % clusters) * csize;
            g_u[m] = base + (c * 3) % csize;
            g_v[m] = next_base + (c * 5 + 2) % csize;
            g_w[m] = weighted ? (int)(25 + c * 9) : 1;
            m++;
        }
    }

    g_graph.n = n;
    g_graph.m = m;
    for (int i = 0; i <= n; i++) g_graph.head[i] = 0;
    for (int e = 0; e < m; e++)
    {
        g_graph.head[g_u[e] + 1]++;
        g_graph.head[g_v[e] + 1]++;
    }
    for (int i = 1; i <= n; i++) g_graph.head[i] += g_graph.head[i - 1];

    int[brandes::MAX_N] pos;
    for (int i = 0; i < n; i++) pos[i] = g_graph.head[i];

    for (int e = 0; e < m; e++)
    {
        int u = g_u[e];
        int v = g_v[e];
        int w = g_w[e];
        int pu = pos[u]++;
        int pv = pos[v]++;
        g_graph.to[pu] = v;
        g_graph.weight[pu] = w;
        g_graph.edge_id[pu] = e;
        g_graph.to[pv] = u;
        g_graph.weight[pv] = w;
        g_graph.edge_id[pv] = e;
    }
}

fn ulong benchmark() @export("benchmark")
{
    ulong acc = 14695981039346656037UL;

    // 1. Unweighted Brandes O(VE) on 128-node community graph
    build_community_graph(128, 0x4252414E44455331UL, false);
    brandes::compute_unweighted_brandes(&g_graph, &g_ws);
    acc ^= brandes::summarize_scores_simd(&g_ws, g_graph.n, g_graph.m);
    acc *= 1099511628211UL;

    // 2. Weighted Brandes on 96-node road/transit graph
    build_community_graph(96, 0x4252414E44455332UL, true);
    brandes::compute_weighted_brandes(&g_graph, &g_ws);
    acc ^= brandes::summarize_scores_simd(&g_ws, g_graph.n, g_graph.m);
    acc *= 1099511628211UL;

    return acc;
}
