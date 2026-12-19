module graph;

const uint MAX_V = 2048;
const uint MAX_E = 49152; // directed edges (up to 24576 undirected edges)

struct CsrGraph
{
    uint num_v;
    uint num_e; // directed edge count = 2 * undirected edges
    ulong total_volume;
    uint[MAX_V + 1] offsets;
    uint[MAX_E] dst;
    uint[MAX_V] deg;
}

struct EdgePair
{
    uint u;
    uint v;
}

EdgePair[MAX_E] g_edge_buf;
uint[MAX_V] g_cursor;

fn ulong splitmix64(ulong* state) @inline
{
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

fn void finalize_csr(CsrGraph* g, uint num_v, uint dir_edges)
{
    g.num_v = num_v;
    g.num_e = dir_edges;
    g.total_volume = (ulong)dir_edges;

    for (uint i = 0; i <= num_v; i++) g.offsets[i] = 0;
    for (uint i = 0; i < num_v; i++) g.deg[i] = 0;

    for (uint e = 0; e < dir_edges; e++)
    {
        uint u = g_edge_buf[e].u;
        g.deg[u] += 1;
    }

    uint sum = 0;
    for (uint i = 0; i < num_v; i++)
    {
        g.offsets[i] = sum;
        g_cursor[i] = sum;
        sum += g.deg[i];
    }
    g.offsets[num_v] = sum;

    for (uint e = 0; e < dir_edges; e++)
    {
        uint u = g_edge_buf[e].u;
        uint pos = g_cursor[u];
        g_cursor[u] = pos + 1;
        g.dst[pos] = g_edge_buf[e].v;
    }
}

fn void append_undirected(uint* ecnt, uint u, uint v) @inline
{
    if (u == v || *ecnt + 2 > MAX_E) return;
    uint c = *ecnt;
    g_edge_buf[c] = { u, v };
    g_edge_buf[c + 1] = { v, u };
    *ecnt = c + 2;
}

// Generate clustered Stochastic Block Model with varying community sizes
fn void gen_clustered_sbm(CsrGraph* g, uint num_v, uint num_clusters, ulong seed)
{
    if (num_v > MAX_V) num_v = MAX_V;
    ulong rng = seed;
    uint ecnt = 0;

    // Assign cluster sizes & build intra-cluster dense cliques/meshes + sparse bridges
    uint cluster_sz = num_v / num_clusters;
    for (uint c = 0; c < num_clusters; c++)
    {
        uint lo = c * cluster_sz;
        uint hi = (c + 1 == num_clusters) ? num_v : (lo + cluster_sz);
        uint csz = hi - lo;

        // Ring + chords inside each cluster
        for (uint i = 0; i < csz; i++)
        {
            uint u = lo + i;
            append_undirected(&ecnt, u, lo + ((i + 1) % csz));
            append_undirected(&ecnt, u, lo + ((i + 3) % csz));
            for (uint t = 0; t < 4; t++)
            {
                uint off = (uint)(splitmix64(&rng) % (ulong)csz);
                append_undirected(&ecnt, u, lo + off);
            }
        }
    }

    // Sparse inter-cluster bridges
    uint bridges = num_v / 3;
    for (uint b = 0; b < bridges; b++)
    {
        uint u = (uint)(splitmix64(&rng) % (ulong)num_v);
        uint v = (uint)(splitmix64(&rng) % (ulong)num_v);
        append_undirected(&ecnt, u, v);
    }

    finalize_csr(g, num_v, ecnt);
}

// Generate scale-free Barabasi-Albert network with triadic closure
fn void gen_triadic_ba(CsrGraph* g, uint num_v, uint m_attach, ulong seed)
{
    if (num_v > MAX_V) num_v = MAX_V;
    ulong rng = seed;
    uint ecnt = 0;

    uint k0 = m_attach + 2;
    for (uint u = 0; u < k0; u++)
    {
        for (uint v = u + 1; v < k0; v++)
        {
            append_undirected(&ecnt, u, v);
        }
    }

    for (uint u = k0; u < num_v; u++)
    {
        uint[8] chosen;
        uint got = 0;
        uint guard = 0;
        while (got < m_attach && guard < 64 && ecnt > 0)
        {
            guard += 1;
            uint target = g_edge_buf[(uint)(splitmix64(&rng) % (ulong)ecnt)].v;
            bool dup = false;
            for (uint k = 0; k < got; k++)
            {
                if (chosen[k] == target) { dup = true; break; }
            }
            if (!dup && target != u)
            {
                chosen[got] = target;
                got += 1;
                append_undirected(&ecnt, u, target);
            }
        }
    }

    finalize_csr(g, num_v, ecnt);
}
