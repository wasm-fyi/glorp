module brandes;

const int MAX_N = 128;
const int MAX_M = 768;
const int MAX_DIR_E = MAX_M * 2;
const int MAX_PREDS = MAX_N * 16;
const int INF_DIST = 0x3FFFFFFF;

struct Graph
{
    int n;
    int m;
    int[MAX_N + 1] head;
    int[MAX_DIR_E] to;
    int[MAX_DIR_E] weight;
    int[MAX_DIR_E] edge_id;
}

struct BrandesWorkspace
{
    int[MAX_N] dist;
    double[MAX_N] sigma;
    double[MAX_N] delta;
    int[MAX_N] stack;
    int[MAX_N] queue;
    // Linked list of DAG predecessors per node
    int[MAX_N] pred_head;
    int[MAX_PREDS] pred_node;
    int[MAX_PREDS] pred_eid;
    int[MAX_PREDS] pred_next;
    int pred_count;
    // Min-heap for weighted Dijkstra Brandes
    int[MAX_N * 8] heap_dist;
    int[MAX_N * 8] heap_node;
    int heap_size;
    // Output centrality scores
    double[MAX_N] node_bc;
    double[MAX_M] edge_bc;
}

fn ulong splitmix64(ulong x) @inline
{
    x += 0x9e3779b97f4a7c15UL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL;
    return x ^ (x >> 31);
}

fn void clear_scores(BrandesWorkspace* ws, int n, int m) @noinline
{
    double[<2>] z = { 0.0, 0.0 };
    for (int i = 0; i < MAX_N; i += 2)
    {
        *(double[<2>]*)&ws.node_bc[i] = z;
    }
    for (int i = 0; i < MAX_M; i += 2)
    {
        *(double[<2>]*)&ws.edge_bc[i] = z;
    }
}

fn void reset_per_source(BrandesWorkspace* ws) @noinline
{
    int[<4>] inf4 = { INF_DIST, INF_DIST, INF_DIST, INF_DIST };
    int[<4>] neg4 = { -1, -1, -1, -1 };
    double[<2>] z2 = { 0.0, 0.0 };
    for (int i = 0; i < MAX_N; i += 4)
    {
        *(int[<4>]*)&ws.dist[i] = inf4;
        *(int[<4>]*)&ws.pred_head[i] = neg4;
    }
    for (int i = 0; i < MAX_N; i += 2)
    {
        *(double[<2>]*)&ws.sigma[i] = z2;
        *(double[<2>]*)&ws.delta[i] = z2;
    }
    ws.pred_count = 0;
    ws.heap_size = 0;
}

fn void add_pred(BrandesWorkspace* ws, int w, int v, int eid) @inline
{
    if (ws.pred_count >= MAX_PREDS) return;
    int idx = ws.pred_count++;
    ws.pred_node[idx] = v;
    ws.pred_eid[idx] = eid;
    ws.pred_next[idx] = ws.pred_head[w];
    ws.pred_head[w] = idx;
}

fn void heap_push(BrandesWorkspace* ws, int d, int v) @inline
{
    if (ws.heap_size >= MAX_N * 8) return;
    int i = ws.heap_size++;
    ws.heap_dist[i] = d;
    ws.heap_node[i] = v;
    while (i > 0)
    {
        int p = (i - 1) >> 1;
        if (ws.heap_dist[p] <= ws.heap_dist[i]) break;
        int td = ws.heap_dist[p];
        int tn = ws.heap_node[p];
        ws.heap_dist[p] = ws.heap_dist[i];
        ws.heap_node[p] = ws.heap_node[i];
        ws.heap_dist[i] = td;
        ws.heap_node[i] = tn;
        i = p;
    }
}

fn void heap_pop(BrandesWorkspace* ws, int* out_d, int* out_v) @inline
{
    *out_d = ws.heap_dist[0];
    *out_v = ws.heap_node[0];
    int n = --ws.heap_size;
    ws.heap_dist[0] = ws.heap_dist[n];
    ws.heap_node[0] = ws.heap_node[n];
    int i = 0;
    while (true)
    {
        int l = i * 2 + 1;
        int r = l + 1;
        int s = i;
        if (l < n && ws.heap_dist[l] < ws.heap_dist[s]) s = l;
        if (r < n && ws.heap_dist[r] < ws.heap_dist[s]) s = r;
        if (s == i) break;
        int td = ws.heap_dist[i];
        int tn = ws.heap_node[i];
        ws.heap_dist[i] = ws.heap_dist[s];
        ws.heap_node[i] = ws.heap_node[s];
        ws.heap_dist[s] = td;
        ws.heap_node[s] = tn;
        i = s;
    }
}

fn void accumulate_dependencies(BrandesWorkspace* ws, int s, int stack_top)
{
    while (stack_top > 0)
    {
        int w = ws.stack[--stack_top];
        double coeff = (1.0 + ws.delta[w]) / ws.sigma[w];
        int p = ws.pred_head[w];
        while (p >= 0)
        {
            int v = ws.pred_node[p];
            int eid = ws.pred_eid[p];
            double contrib = ws.sigma[v] * coeff;
            ws.delta[v] += contrib;
            ws.edge_bc[eid] += contrib * 0.5;
            p = ws.pred_next[p];
        }
        if (w != s)
        {
            ws.node_bc[w] += ws.delta[w] * 0.5;
        }
    }
}

fn void compute_unweighted_brandes(Graph* g, BrandesWorkspace* ws)
{
    clear_scores(ws, g.n, g.m);
    for (int s = 0; s < g.n; s++)
    {
        reset_per_source(ws);
        ws.dist[s] = 0;
        ws.sigma[s] = 1.0;

        int qh = 0;
        int qt = 0;
        int sp = 0;
        ws.queue[qt++] = s;

        while (qh < qt)
        {
            int v = ws.queue[qh++];
            ws.stack[sp++] = v;
            int dv = ws.dist[v];
            int e0 = g.head[v];
            int e1 = g.head[v + 1];
            for (int e = e0; e < e1; e++)
            {
                int w = g.to[e];
                if (ws.dist[w] == INF_DIST)
                {
                    ws.dist[w] = dv + 1;
                    ws.queue[qt++] = w;
                }
                if (ws.dist[w] == dv + 1)
                {
                    ws.sigma[w] += ws.sigma[v];
                    add_pred(ws, w, v, g.edge_id[e]);
                }
            }
        }
        accumulate_dependencies(ws, s, sp);
    }
}

fn void compute_weighted_brandes(Graph* g, BrandesWorkspace* ws)
{
    clear_scores(ws, g.n, g.m);
    for (int s = 0; s < g.n; s++)
    {
        reset_per_source(ws);
        ws.dist[s] = 0;
        ws.sigma[s] = 1.0;
        heap_push(ws, 0, s);

        int sp = 0;
        while (ws.heap_size > 0)
        {
            int dv = 0;
            int v = 0;
            heap_pop(ws, &dv, &v);
            if (dv != ws.dist[v]) continue;
            ws.stack[sp++] = v;

            int e0 = g.head[v];
            int e1 = g.head[v + 1];
            for (int e = e0; e < e1; e++)
            {
                int w = g.to[e];
                int nd = dv + g.weight[e];
                if (nd < ws.dist[w])
                {
                    ws.dist[w] = nd;
                    ws.sigma[w] = ws.sigma[v];
                    ws.pred_head[w] = -1;
                    add_pred(ws, w, v, g.edge_id[e]);
                    heap_push(ws, nd, w);
                }
                else if (nd == ws.dist[w])
                {
                    ws.sigma[w] += ws.sigma[v];
                    add_pred(ws, w, v, g.edge_id[e]);
                }
            }
        }
        accumulate_dependencies(ws, s, sp);
    }
}

fn ulong summarize_scores_simd(BrandesWorkspace* ws, int n, int m) @noinline
{
    float[<4>] scale = { 1000.0f, 1000.0f, 1000.0f, 1000.0f };
    int[<4>] max_q = { 0, 0, 0, 0 };
    ulong h = 14695981039346656037UL;

    for (int i = 0; i < n; i += 4)
    {
        float[<4>] v = {
            (float)ws.node_bc[i],
            (float)ws.node_bc[i + 1],
            (float)ws.node_bc[i + 2],
            (float)ws.node_bc[i + 3]
        };
        float[<4>] sv = v * scale;
        int[<4>] q = { (int)sv[0], (int)sv[1], (int)sv[2], (int)sv[3] };
        max_q = $$max(max_q, q);
        for (int k = 0; k < 4; k++)
        {
            if (i + k < n)
            {
                h ^= (ulong)(uint)q[k];
                h *= 1099511628211UL;
            }
        }
    }
    for (int i = 0; i < m; i += 4)
    {
        float[<4>] v = {
            (float)ws.edge_bc[i],
            (float)ws.edge_bc[i + 1],
            (float)ws.edge_bc[i + 2],
            (float)ws.edge_bc[i + 3]
        };
        float[<4>] sv = v * scale;
        int[<4>] q = { (int)sv[0], (int)sv[1], (int)sv[2], (int)sv[3] };
        max_q = $$max(max_q, q);
        for (int k = 0; k < 4; k++)
        {
            if (i + k < m)
            {
                h ^= (ulong)(uint)q[k];
                h *= 1099511628211UL;
            }
        }
    }
    h ^= (ulong)(uint)max_q[0] ^ ((ulong)(uint)max_q[1] << 16) ^ ((ulong)(uint)max_q[2] << 32) ^ ((ulong)(uint)max_q[3] << 48);
    h *= 1099511628211UL;
    return h;
}
