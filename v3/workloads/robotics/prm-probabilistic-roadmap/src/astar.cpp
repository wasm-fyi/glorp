#include "prm.hpp"
#include "glorp_shim.h"

namespace prm {

struct HeapItem {
    int32_t node;
    float f;
};

static void heap_push(HeapItem *h, int32_t &sz, int32_t node, float f) {
    int32_t i = sz++;
    h[i] = {node, f};
    while (i > 0) {
        int32_t p = (i - 1) >> 1;
        if (h[p].f <= h[i].f) break;
        HeapItem tmp = h[p]; h[p] = h[i]; h[i] = tmp;
        i = p;
    }
}

static HeapItem heap_pop(HeapItem *h, int32_t &sz) {
    HeapItem top = h[0];
    h[0] = h[--sz];
    int32_t i = 0;
    while (true) {
        int32_t l = i * 2 + 1;
        int32_t r = l + 1;
        int32_t best = i;
        if (l < sz && h[l].f < h[best].f) best = l;
        if (r < sz && h[r].f < h[best].f) best = r;
        if (best == i) break;
        HeapItem tmp = h[i]; h[i] = h[best]; h[best] = tmp;
        i = best;
    }
    return top;
}

static int32_t connect_query_node(const Roadmap &rm, const Config &q, int32_t *out_nbrs, float *out_dists) {
    /* Find up to 8 closest collision-free roadmap milestones */
    int32_t cand_id[24];
    float cand_d[24];
    int32_t nc = 0;

    for (int32_t i = 0; i < rm.n_nodes; i++) {
        float d = config_distance(rm.cell, q, rm.nodes[i]);
        if (nc < 24) {
            cand_id[nc] = i;
            cand_d[nc] = d;
            nc++;
            int32_t m = nc - 1;
            while (m > 0 && cand_d[m] < cand_d[m - 1]) {
                float td = cand_d[m]; cand_d[m] = cand_d[m - 1]; cand_d[m - 1] = td;
                int32_t ti = cand_id[m]; cand_id[m] = cand_id[m - 1]; cand_id[m - 1] = ti;
                m--;
            }
        } else if (d < cand_d[23]) {
            cand_id[23] = i;
            cand_d[23] = d;
            int32_t m = 23;
            while (m > 0 && cand_d[m] < cand_d[m - 1]) {
                float td = cand_d[m]; cand_d[m] = cand_d[m - 1]; cand_d[m - 1] = td;
                int32_t ti = cand_id[m]; cand_id[m] = cand_id[m - 1]; cand_id[m - 1] = ti;
                m--;
            }
        }
    }

    int32_t cnt = 0;
    for (int32_t k = 0; k < nc && cnt < 8; k++) {
        if (is_edge_valid(rm.cell, q, rm.nodes[cand_id[k]], 0.14f)) {
            out_nbrs[cnt] = cand_id[k];
            out_dists[cnt] = cand_d[k];
            cnt++;
        }
    }
    return cnt;
}

QueryResult query_prm_astar(Roadmap &rm, const Config &start, const Config &goal) {
    QueryResult res{false, 0, 0.0f, 0.0f, 0};
    if (!is_config_valid(rm.cell, start) || !is_config_valid(rm.cell, goal)) {
        return res;
    }

    int32_t start_nbrs[8], goal_nbrs[8];
    float start_dists[8], goal_dists[8];
    int32_t n_sn = connect_query_node(rm, start, start_nbrs, start_dists);
    int32_t n_gn = connect_query_node(rm, goal, goal_nbrs, goal_dists);
    if (n_sn == 0 || n_gn == 0) return res;

    const int32_t n = rm.n_nodes;
    const int32_t goal_id = n;
    float *g_score = (float *)glorp_malloc((size_t)(n + 1) * sizeof(float));
    int32_t *parent = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    uint8_t *closed = (uint8_t *)glorp_calloc((size_t)(n + 1), sizeof(uint8_t));
    float *goal_edge_cost = (float *)glorp_malloc((size_t)n * sizeof(float));

    for (int32_t i = 0; i <= n; i++) {
        g_score[i] = 1e30f;
        parent[i] = -1;
    }
    for (int32_t i = 0; i < n; i++) goal_edge_cost[i] = -1.0f;
    for (int32_t k = 0; k < n_gn; k++) goal_edge_cost[goal_nbrs[k]] = goal_dists[k];

    HeapItem *heap = (HeapItem *)glorp_malloc((size_t)(n * 8 + 32) * sizeof(HeapItem));
    int32_t heap_sz = 0;

    for (int32_t k = 0; k < n_sn; k++) {
        int32_t u = start_nbrs[k];
        g_score[u] = start_dists[k];
        parent[u] = -2; /* connected directly to start */
        float h = config_distance(rm.cell, rm.nodes[u], goal);
        heap_push(heap, heap_sz, u, g_score[u] + h);
    }

    while (heap_sz > 0) {
        HeapItem cur = heap_pop(heap, heap_sz);
        int32_t u = cur.node;
        if (closed[u]) continue;
        closed[u] = 1;
        res.expanded++;

        if (u == goal_id) {
            res.found = true;
            break;
        }

        /* Check direct edge to goal */
        if (goal_edge_cost[u] >= 0.0f) {
            float ng = g_score[u] + goal_edge_cost[u];
            if (ng < g_score[goal_id]) {
                g_score[goal_id] = ng;
                parent[goal_id] = u;
                heap_push(heap, heap_sz, goal_id, ng);
            }
        }

        /* Expand roadmap neighbors */
        for (int32_t e = rm.head[u]; e != -1; e = rm.edges[e].next) {
            int32_t v = rm.edges[e].to;
            if (closed[v]) continue;
            float ng = g_score[u] + rm.edges[e].cost;
            if (ng < g_score[v]) {
                g_score[v] = ng;
                parent[v] = u;
                float h = config_distance(rm.cell, rm.nodes[v], goal);
                heap_push(heap, heap_sz, v, ng + h);
            }
        }
    }

    if (res.found) {
        res.raw_cost = g_score[goal_id];
        Config *path = (Config *)glorp_malloc((size_t)(n + 2) * sizeof(Config));
        int32_t rev_idx[MAX_NODES + 2];
        int32_t rlen = 0;
        int32_t cur = parent[goal_id];
        while (cur >= 0 && rlen < MAX_NODES) {
            rev_idx[rlen++] = cur;
            cur = parent[cur];
        }
        int32_t plen = 0;
        path[plen++] = start;
        for (int32_t i = rlen - 1; i >= 0; i--) {
            path[plen++] = rm.nodes[rev_idx[i]];
        }
        path[plen++] = goal;

        /* Deterministic greedy shortcut path smoothing */
        for (int pass = 0; pass < 16 && plen > 2; pass++) {
            int32_t i = (pass * 3) % (plen - 2);
            int32_t j = i + 2 + (pass % (plen - 1 - i));
            if (j >= plen) j = plen - 1;
            if (j - i >= 2 && is_edge_valid(rm.cell, path[i], path[j], 0.14f)) {
                int32_t shift = j - i - 1;
                for (int32_t k = i + 1; k + shift < plen; k++) {
                    path[k] = path[k + shift];
                }
                plen -= shift;
            }
        }

        res.path_len = plen;
        float sc = 0.0f;
        for (int32_t i = 0; i + 1 < plen; i++) {
            sc += config_distance(rm.cell, path[i], path[i + 1]);
        }
        res.smooth_cost = sc;
        glorp_free(path);
    }

    glorp_free(g_score);
    glorp_free(parent);
    glorp_free(closed);
    glorp_free(goal_edge_cost);
    glorp_free(heap);
    return res;
}

} // namespace prm
