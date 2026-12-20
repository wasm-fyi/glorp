module hpastar;
import types;
import influence;

const int MAX_PORTALS = 256;
const int MAX_EDGES_PER_PORTAL = 16;

struct Portal
{
    short x;
    short y;
    short cluster;
    short edge_count;
    short[MAX_EDGES_PER_PORTAL] adj_to;
    float[MAX_EDGES_PER_PORTAL] adj_cost;
}

struct HpaGraph
{
    Portal[MAX_PORTALS] portals;
    int portal_count;
    // Cluster -> list of portal indices (up to 16 per 8x8 cluster; C3 outer dim is rightmost)
    short[16][types::NUM_CLUSTERS] cluster_portals;
    short[types::NUM_CLUSTERS] cluster_portal_cnt;

    // Reusable tile-level A* workspace for intra-cluster distance & local refinement
    float[types::MAP_CELLS] g_cost;
    int[types::MAP_CELLS] visited_gen;
    short[types::MAP_CELLS] came_from;
    short[types::MAP_CELLS] open_heap;
    float[types::MAP_CELLS] open_f;
    int gen_counter;

    // Abstract portal-graph A* workspace
    float[MAX_PORTALS] p_g;
    float[MAX_PORTALS] p_f;
    short[MAX_PORTALS] p_parent;
    char[MAX_PORTALS] p_closed;
    char[MAX_PORTALS] p_open;
    uint routes_computed;
    uint abstract_expansions;
}

fn int cluster_of(int x, int y) @inline
{
    return (y / types::CLUSTER_SIZE) * types::CLUSTERS_X + (x / types::CLUSTER_SIZE);
}

fn int add_portal(HpaGraph* g, int x, int y)
{
    int cl = cluster_of(x, y);
    // Deduplicate existing portal at exact tile
    int cnt = (int)g.cluster_portal_cnt[cl];
    for (int i = 0; i < cnt; i++)
    {
        int pid = (int)g.cluster_portals[cl][i];
        if ((int)g.portals[pid].x == x && (int)g.portals[pid].y == y) return pid;
    }
    if (g.portal_count >= MAX_PORTALS || cnt >= 16) return -1;
    int pid = g.portal_count++;
    g.portals[pid].x = (short)x;
    g.portals[pid].y = (short)y;
    g.portals[pid].cluster = (short)cl;
    g.portals[pid].edge_count = 0;
    g.cluster_portals[cl][cnt] = (short)pid;
    g.cluster_portal_cnt[cl] = (short)(cnt + 1);
    return pid;
}

fn void add_edge(HpaGraph* g, int a, int b, float cost)
{
    if (a < 0 || b < 0 || a == b) return;
    Portal* pa = &g.portals[a];
    for (int i = 0; i < (int)pa.edge_count; i++)
    {
        if ((int)pa.adj_to[i] == b)
        {
            if (cost < pa.adj_cost[i]) pa.adj_cost[i] = cost;
            return;
        }
    }
    if ((int)pa.edge_count < MAX_EDGES_PER_PORTAL)
    {
        pa.adj_to[pa.edge_count] = (short)b;
        pa.adj_cost[pa.edge_count] = cost;
        pa.edge_count++;
    }
}

fn void heap_push(HpaGraph* g, int* hsz, short cell, float fval)
{
    int i = *hsz;
    if (i >= types::MAP_CELLS) return;
    *hsz = i + 1;
    g.open_heap[i] = cell;
    g.open_f[i] = fval;
    while (i > 0)
    {
        int p = (i - 1) >> 1;
        if (g.open_f[p] <= g.open_f[i]) break;
        short tc = g.open_heap[p]; g.open_heap[p] = g.open_heap[i]; g.open_heap[i] = tc;
        float tf = g.open_f[p];    g.open_f[p] = g.open_f[i];       g.open_f[i] = tf;
        i = p;
    }
}

fn short heap_pop(HpaGraph* g, int* hsz)
{
    short top = g.open_heap[0];
    int n = *hsz - 1;
    *hsz = n;
    if (n > 0)
    {
        g.open_heap[0] = g.open_heap[n];
        g.open_f[0] = g.open_f[n];
        int i = 0;
        while (true)
        {
            int l = (i << 1) + 1;
            int r = l + 1;
            int sm = i;
            if (l < n && g.open_f[l] < g.open_f[sm]) sm = l;
            if (r < n && g.open_f[r] < g.open_f[sm]) sm = r;
            if (sm == i) break;
            short tc = g.open_heap[i]; g.open_heap[i] = g.open_heap[sm]; g.open_heap[sm] = tc;
            float tf = g.open_f[i];    g.open_f[i] = g.open_f[sm];       g.open_f[sm] = tf;
            i = sm;
        }
    }
    return top;
}

// Tile-level A* bounded inside one 8x8 cluster (used for exact intra-cluster edge costs)
fn float intra_cluster_astar(HpaGraph* g, types::Battlefield* bf, int cl, int sx, int sy, int gx, int gy)
{
    int min_x = (cl % types::CLUSTERS_X) * types::CLUSTER_SIZE;
    int min_y = (cl / types::CLUSTERS_X) * types::CLUSTER_SIZE;
    int max_x = min_x + types::CLUSTER_SIZE - 1;
    int max_y = min_y + types::CLUSTER_SIZE - 1;

    g.gen_counter++;
    int gen = g.gen_counter;
    int start_idx = sy * types::MAP_W + sx;
    int goal_idx  = gy * types::MAP_W + gx;

    g.visited_gen[start_idx] = gen;
    g.g_cost[start_idx] = 0.0f;

    int hsz = 0;
    float h0 = types::fabs_f32((float)(gx - sx)) + types::fabs_f32((float)(gy - sy));
    heap_push(g, &hsz, (short)start_idx, h0);

    int[4] dxs = { 1, -1, 0, 0 };
    int[4] dys = { 0, 0, 1, -1 };

    while (hsz > 0)
    {
        int cur = (int)heap_pop(g, &hsz);
        if (cur == goal_idx) return g.g_cost[cur];

        int cx = cur % types::MAP_W;
        int cy = cur / types::MAP_W;
        float cg = g.g_cost[cur];

        for (int d = 0; d < 4; d++)
        {
            int nx = cx + dxs[d];
            int ny = cy + dys[d];
            if (nx < min_x || nx > max_x || ny < min_y || ny > max_y) continue;
            if (!types::is_walkable(bf, nx, ny)) continue;
            int nidx = ny * types::MAP_W + nx;
            float ng = cg + bf.move_cost[nidx];
            if (g.visited_gen[nidx] != gen || ng < g.g_cost[nidx])
            {
                g.visited_gen[nidx] = gen;
                g.g_cost[nidx] = ng;
                float h = types::fabs_f32((float)(gx - nx)) + types::fabs_f32((float)(gy - ny));
                heap_push(g, &hsz, (short)nidx, ng + h);
            }
        }
    }
    return -1.0f;
}

// Build complete HPA* abstract cluster-portal graph from the 64x64 terrain map
fn void build_abstract_graph(HpaGraph* g, types::Battlefield* bf)
{
    g.portal_count = 0;
    g.gen_counter = 0;
    g.routes_computed = 0;
    g.abstract_expansions = 0;
    for (int i = 0; i < types::NUM_CLUSTERS; i++) g.cluster_portal_cnt[i] = 0;
    for (int i = 0; i < types::MAP_CELLS; i++) g.visited_gen[i] = 0;

    // 1. Discover inter-cluster border entrances along vertical borders (cx | cx+1)
    for (int cy = 0; cy < types::CLUSTERS_Y; cy++)
    {
        for (int cx = 0; cx < types::CLUSTERS_X - 1; cx++)
        {
            int bx = (cx + 1) * types::CLUSTER_SIZE - 1;
            int y0 = cy * types::CLUSTER_SIZE;
            int y = y0;
            while (y < y0 + types::CLUSTER_SIZE)
            {
                if (types::is_walkable(bf, bx, y) && types::is_walkable(bf, bx + 1, y))
                {
                    int run_start = y;
                    while (y < y0 + types::CLUSTER_SIZE &&
                           types::is_walkable(bf, bx, y) && types::is_walkable(bf, bx + 1, y))
                    {
                        y++;
                    }
                    int mid = (run_start + y - 1) >> 1;
                    int p1 = add_portal(g, bx, mid);
                    int p2 = add_portal(g, bx + 1, mid);
                    float step_cost = 0.5f * (bf.move_cost[mid * types::MAP_W + bx] + bf.move_cost[mid * types::MAP_W + bx + 1]);
                    add_edge(g, p1, p2, step_cost);
                    add_edge(g, p2, p1, step_cost);
                }
                else
                {
                    y++;
                }
            }
        }
    }

    // 2. Discover inter-cluster border entrances along horizontal borders (cy | cy+1)
    for (int cy = 0; cy < types::CLUSTERS_Y - 1; cy++)
    {
        for (int cx = 0; cx < types::CLUSTERS_X; cx++)
        {
            int by = (cy + 1) * types::CLUSTER_SIZE - 1;
            int x0 = cx * types::CLUSTER_SIZE;
            int x = x0;
            while (x < x0 + types::CLUSTER_SIZE)
            {
                if (types::is_walkable(bf, x, by) && types::is_walkable(bf, x, by + 1))
                {
                    int run_start = x;
                    while (x < x0 + types::CLUSTER_SIZE &&
                           types::is_walkable(bf, x, by) && types::is_walkable(bf, x, by + 1))
                    {
                        x++;
                    }
                    int mid = (run_start + x - 1) >> 1;
                    int p1 = add_portal(g, mid, by);
                    int p2 = add_portal(g, mid, by + 1);
                    float step_cost = 0.5f * (bf.move_cost[by * types::MAP_W + mid] + bf.move_cost[(by + 1) * types::MAP_W + mid]);
                    add_edge(g, p1, p2, step_cost);
                    add_edge(g, p2, p1, step_cost);
                }
                else
                {
                    x++;
                }
            }
        }
    }

    // 3. Connect all intra-cluster portal pairs via exact bounded A* shortest paths
    for (int cl = 0; cl < types::NUM_CLUSTERS; cl++)
    {
        int cnt = (int)g.cluster_portal_cnt[cl];
        for (int i = 0; i < cnt; i++)
        {
            int pa = (int)g.cluster_portals[cl][i];
            for (int j = i + 1; j < cnt; j++)
            {
                int pb = (int)g.cluster_portals[cl][j];
                float dist = intra_cluster_astar(
                    g, bf, cl,
                    (int)g.portals[pa].x, (int)g.portals[pa].y,
                    (int)g.portals[pb].x, (int)g.portals[pb].y
                );
                if (dist >= 0.0f)
                {
                    add_edge(g, pa, pb, dist);
                    add_edge(g, pb, pa, dist);
                }
            }
        }
    }
}

// Compute hierarchical threat-aware HPA* route from (sx, sy) to (gx, gy),
// writing up to 16 abstract waypoints into out_x/out_y. Returns waypoint count.
fn int find_hierarchical_path(
    HpaGraph* g,
    types::Battlefield* bf,
    influence::InfluenceMap* im,
    char faction,
    int sx, int sy, int gx, int gy,
    int* out_x, int* out_y
)
{
    g.routes_computed++;
    sx = (int)types::clamp_f32((float)sx, 1.0f, (float)(types::MAP_W - 2));
    sy = (int)types::clamp_f32((float)sy, 1.0f, (float)(types::MAP_H - 2));
    gx = (int)types::clamp_f32((float)gx, 1.0f, (float)(types::MAP_W - 2));
    gy = (int)types::clamp_f32((float)gy, 1.0f, (float)(types::MAP_H - 2));

    int scl = cluster_of(sx, sy);
    int gcl = cluster_of(gx, gy);

    if (scl == gcl || g.cluster_portal_cnt[scl] == 0 || g.cluster_portal_cnt[gcl] == 0)
    {
        out_x[0] = gx;
        out_y[0] = gy;
        return 1;
    }

    int n = g.portal_count;
    for (int i = 0; i < n; i++)
    {
        g.p_g[i] = 1e9f;
        g.p_f[i] = 1e9f;
        g.p_parent[i] = -1;
        g.p_closed[i] = 0;
        g.p_open[i] = 0;
    }

    // Seed open set with portals in start cluster
    for (int i = 0; i < (int)g.cluster_portal_cnt[scl]; i++)
    {
        int pid = (int)g.cluster_portals[scl][i];
        float px = (float)g.portals[pid].x;
        float py = (float)g.portals[pid].y;
        float d_start = types::sqrt_f32((px - (float)sx) * (px - (float)sx) + (py - (float)sy) * (py - (float)sy));
        float h_goal  = types::sqrt_f32((px - (float)gx) * (px - (float)gx) + (py - (float)gy) * (py - (float)gy));
        g.p_g[pid] = d_start;
        g.p_f[pid] = d_start + h_goal;
        g.p_open[pid] = 1;
    }

    // Mark goal cluster portals
    int best_goal_pid = -1;
    float best_goal_total = 1e9f;

    while (true)
    {
        int cur = -1;
        float cur_f = 1e9f;
        for (int i = 0; i < n; i++)
        {
            if (g.p_open[i] != 0 && g.p_f[i] < cur_f)
            {
                cur_f = g.p_f[i];
                cur = i;
            }
        }
        if (cur < 0 || cur_f >= best_goal_total) break;

        g.p_open[cur] = 0;
        g.p_closed[cur] = 1;
        g.abstract_expansions++;

        Portal* pc = &g.portals[cur];
        if ((int)pc.cluster == gcl)
        {
            float dx = (float)pc.x - (float)gx;
            float dy = (float)pc.y - (float)gy;
            float total = g.p_g[cur] + types::sqrt_f32(dx * dx + dy * dy);
            if (total < best_goal_total)
            {
                best_goal_total = total;
                best_goal_pid = cur;
            }
        }

        for (int e = 0; e < (int)pc.edge_count; e++)
        {
            int nxt = (int)pc.adj_to[e];
            if (g.p_closed[nxt] != 0) continue;
            // Threat-aware edge weight using live influence map
            float threat = influence::sample_threat(im, faction, (int)g.portals[nxt].x, (int)g.portals[nxt].y);
            float ng = g.p_g[cur] + pc.adj_cost[e] + threat * 0.85f;
            if (ng < g.p_g[nxt])
            {
                g.p_g[nxt] = ng;
                float hx = (float)g.portals[nxt].x - (float)gx;
                float hy = (float)g.portals[nxt].y - (float)gy;
                g.p_f[nxt] = ng + types::sqrt_f32(hx * hx + hy * hy);
                g.p_parent[nxt] = (short)cur;
                g.p_open[nxt] = 1;
            }
        }
    }

    if (best_goal_pid < 0)
    {
        out_x[0] = gx;
        out_y[0] = gy;
        return 1;
    }

    // Reconstruct reversed portal chain into temporary stack
    int[32] rev_x;
    int[32] rev_y;
    int rlen = 0;
    int p = best_goal_pid;
    while (p >= 0 && rlen < 30)
    {
        rev_x[rlen] = (int)g.portals[p].x;
        rev_y[rlen] = (int)g.portals[p].y;
        rlen++;
        p = (int)g.p_parent[p];
    }

    int out_len = 0;
    int stride = rlen > 14 ? 2 : 1;
    for (int i = rlen - 1; i >= 0 && out_len < 15; i -= stride)
    {
        out_x[out_len] = rev_x[i];
        out_y[out_len] = rev_y[i];
        out_len++;
    }
    out_x[out_len] = gx;
    out_y[out_len] = gy;
    out_len++;
    return out_len;
}
