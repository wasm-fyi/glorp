#include "graph.h"
#include "glorp_shim.h"

typedef struct {
    int32_t v;
    int32_t orig_eid; // >= 0: forward edge index; < 0: unused
    int32_t rev_eid;  // >= 0: reversed edge from P1
    int64_t w;
    bool enabled;
    int32_t next;
} ResArc;

typedef struct {
    int64_t dist;
    int32_t v;
} HeapNode;

typedef struct {
    HeapNode *data;
    int32_t size;
    int32_t cap;
} MinHeap;

static void heap_push(MinHeap *h, int64_t dist, int32_t v) {
    int32_t i = h->size++;
    while (i > 0) {
        int32_t p = (i - 1) >> 1;
        if (h->data[p].dist <= dist) break;
        h->data[i] = h->data[p];
        i = p;
    }
    h->data[i].dist = dist;
    h->data[i].v = v;
}

static HeapNode heap_pop(MinHeap *h) {
    HeapNode top = h->data[0];
    HeapNode last = h->data[--h->size];
    int32_t i = 0;
    while (true) {
        int32_t l = (i << 1) + 1;
        int32_t r = l + 1;
        if (l >= h->size) break;
        int32_t best = l;
        if (r < h->size && h->data[r].dist < h->data[l].dist) {
            best = r;
        }
        if (last.dist <= h->data[best].dist) break;
        h->data[i] = h->data[best];
        i = best;
    }
    if (h->size > 0) {
        h->data[i] = last;
    }
    return top;
}

Graph *graph_create(int32_t n, int32_t cap_m) {
    Graph *g = (Graph *)glorp_malloc(sizeof(Graph));
    g->n = n;
    g->m = 0;
    g->cap_m = cap_m;
    g->edges = (DirEdge *)glorp_malloc((size_t)cap_m * sizeof(DirEdge));
    return g;
}

void graph_add_edge(Graph *g, int32_t u, int32_t v, int32_t w) {
    if (g->m >= g->cap_m || u == v) return;
    g->edges[g->m].u = u;
    g->edges[g->m].v = v;
    g->edges[g->m].w = w;
    g->m++;
}

void graph_add_bidir(Graph *g, int32_t u, int32_t v, int32_t w) {
    graph_add_edge(g, u, v, w);
    graph_add_edge(g, v, u, w);
}

static void dijkstra_csr(
    int32_t n,
    const int32_t *head,
    const ResArc *arcs,
    int32_t s,
    int64_t *dist,
    int32_t *prev_v,
    int32_t *prev_arc,
    MinHeap *heap
) {
    for (int32_t i = 0; i < n; i++) {
        dist[i] = INF_COST;
        prev_v[i] = -1;
        prev_arc[i] = -1;
    }
    heap->size = 0;
    dist[s] = 0;
    heap_push(heap, 0, s);

    while (heap->size > 0) {
        HeapNode cur = heap_pop(heap);
        int32_t u = cur.v;
        if (cur.dist > dist[u]) continue;
        for (int32_t a = head[u]; a != -1; a = arcs[a].next) {
            if (!arcs[a].enabled) continue;
            int32_t v = arcs[a].v;
            int64_t nd = cur.dist + arcs[a].w;
            if (nd < dist[v]) {
                dist[v] = nd;
                prev_v[v] = u;
                prev_arc[v] = a;
                heap_push(heap, nd, v);
            }
        }
    }
}

static int64_t compute_greedy_second_path(
    const Graph *g,
    const bool *blocked_edge,
    int32_t s,
    int32_t t,
    MinHeap *heap
) {
    int32_t n = g->n;
    int32_t m = g->m;
    int32_t *head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    ResArc *arcs = (ResArc *)glorp_malloc((size_t)m * sizeof(ResArc));
    for (int32_t i = 0; i < n; i++) head[i] = -1;
    for (int32_t e = 0; e < m; e++) {
        arcs[e].v = g->edges[e].v;
        arcs[e].orig_eid = e;
        arcs[e].rev_eid = -1;
        arcs[e].w = g->edges[e].w;
        arcs[e].enabled = !blocked_edge[e];
        arcs[e].next = head[g->edges[e].u];
        head[g->edges[e].u] = e;
    }
    int64_t *dist = (int64_t *)glorp_malloc((size_t)n * sizeof(int64_t));
    int32_t *pv = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *pa = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    dijkstra_csr(n, head, arcs, s, dist, pv, pa, heap);
    return dist[t];
}

static bool extract_path_dfs(
    int32_t u,
    int32_t t,
    const int32_t *adj_head,
    const int32_t *adj_to,
    const int32_t *adj_eid,
    const int32_t *adj_next,
    bool *arc_used,
    int32_t *out_edges,
    int32_t *out_len,
    int32_t max_len
) {
    if (u == t) return true;
    if (*out_len >= max_len) return false;
    for (int32_t a = adj_head[u]; a != -1; a = adj_next[a]) {
        if (arc_used[a]) continue;
        arc_used[a] = true;
        int32_t pos = *out_len;
        out_edges[pos] = adj_eid[a];
        *out_len = pos + 1;
        if (extract_path_dfs(adj_to[a], t, adj_head, adj_to, adj_eid, adj_next, arc_used, out_edges, out_len, max_len)) {
            return true;
        }
        *out_len = pos;
        arc_used[a] = false;
    }
    return false;
}

DisjointPairResult suurballe_edge_disjoint(const Graph *g, int32_t s, int32_t t) {
    DisjointPairResult res;
    res.edges1 = NULL;
    res.edges2 = NULL;
    res.len1 = 0;
    res.len2 = 0;
    res.total_cost = INF_COST;
    res.p1_cost = INF_COST;
    res.greedy_two_cost = INF_COST;
    res.feasible = false;
    res.verified = false;

    int32_t n = g->n;
    int32_t m = g->m;

    int32_t *head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    ResArc *arcs = (ResArc *)glorp_malloc((size_t)(2 * m) * sizeof(ResArc));
    for (int32_t i = 0; i < n; i++) head[i] = -1;

    for (int32_t e = 0; e < m; e++) {
        int32_t u = g->edges[e].u;
        int32_t v = g->edges[e].v;
        int32_t f = 2 * e;
        int32_t r = 2 * e + 1;

        arcs[f].v = v;
        arcs[f].orig_eid = e;
        arcs[f].rev_eid = -1;
        arcs[f].w = g->edges[e].w;
        arcs[f].enabled = true;
        arcs[f].next = head[u];
        head[u] = f;

        arcs[r].v = u;
        arcs[r].orig_eid = -1;
        arcs[r].rev_eid = e;
        arcs[r].w = 0;
        arcs[r].enabled = false;
        arcs[r].next = head[v];
        head[v] = r;
    }

    MinHeap heap;
    heap.cap = 4 * m + n + 16;
    heap.data = (HeapNode *)glorp_malloc((size_t)heap.cap * sizeof(HeapNode));
    heap.size = 0;

    int64_t *d1 = (int64_t *)glorp_malloc((size_t)n * sizeof(int64_t));
    int32_t *pv1 = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *pa1 = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    // Step 1: First shortest path P1 from s to t
    dijkstra_csr(n, head, arcs, s, d1, pv1, pa1, &heap);
    if (d1[t] >= INF_COST) {
        return res;
    }
    res.p1_cost = d1[t];

    // Step 2: Reweight all reachable forward edges with Johnson potentials d1[]
    for (int32_t e = 0; e < m; e++) {
        int32_t u = g->edges[e].u;
        int32_t v = g->edges[e].v;
        int32_t f = 2 * e;
        if (d1[u] < INF_COST && d1[v] < INF_COST) {
            arcs[f].w = (int64_t)g->edges[e].w + d1[u] - d1[v];
        } else {
            arcs[f].enabled = false;
        }
    }

    // Step 3: Reverse P1 edges in residual graph
    bool *in_p1 = (bool *)glorp_calloc((size_t)m, sizeof(bool));
    int32_t cur = t;
    while (cur != s) {
        int32_t a = pa1[cur];
        int32_t eid = arcs[a].orig_eid;
        in_p1[eid] = true;
        arcs[2 * eid].enabled = false;
        arcs[2 * eid + 1].enabled = true;
        arcs[2 * eid + 1].w = 0;
        cur = pv1[cur];
    }

    // Compare against naive greedy shortest-path-first
    int64_t greedy_p2 = compute_greedy_second_path(g, in_p1, s, t, &heap);
    if (greedy_p2 < INF_COST) {
        res.greedy_two_cost = d1[t] + greedy_p2;
    }

    // Step 4: Second Dijkstra on potential-reweighted residual graph
    int64_t *d2 = (int64_t *)glorp_malloc((size_t)n * sizeof(int64_t));
    int32_t *pv2 = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *pa2 = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    dijkstra_csr(n, head, arcs, s, d2, pv2, pa2, &heap);
    if (d2[t] >= INF_COST) {
        return res;
    }

    // Step 5: Symmetric-difference cancellation of opposing edges
    bool *in_final = (bool *)glorp_malloc((size_t)m * sizeof(bool));
    for (int32_t e = 0; e < m; e++) {
        in_final[e] = in_p1[e];
    }

    cur = t;
    while (cur != s) {
        int32_t a = pa2[cur];
        if (arcs[a].orig_eid >= 0) {
            in_final[arcs[a].orig_eid] = true;
        } else {
            // Reversed P1 edge used in P2 -> cancels opposing pair!
            in_final[arcs[a].rev_eid] = false;
        }
        cur = pv2[cur];
    }

    // Step 6: Extract two edge-disjoint s->t paths from remaining active edges
    int32_t active_cnt = 0;
    for (int32_t e = 0; e < m; e++) {
        if (in_final[e]) active_cnt++;
    }

    int32_t *sub_head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *sub_to = (int32_t *)glorp_malloc((size_t)(active_cnt + 1) * sizeof(int32_t));
    int32_t *sub_eid = (int32_t *)glorp_malloc((size_t)(active_cnt + 1) * sizeof(int32_t));
    int32_t *sub_next = (int32_t *)glorp_malloc((size_t)(active_cnt + 1) * sizeof(int32_t));
    bool *arc_used = (bool *)glorp_calloc((size_t)(active_cnt + 1), sizeof(bool));
    for (int32_t i = 0; i < n; i++) sub_head[i] = -1;

    int32_t ptr = 0;
    for (int32_t e = 0; e < m; e++) {
        if (!in_final[e]) continue;
        sub_to[ptr] = g->edges[e].v;
        sub_eid[ptr] = e;
        sub_next[ptr] = sub_head[g->edges[e].u];
        sub_head[g->edges[e].u] = ptr;
        ptr++;
    }

    res.edges1 = (int32_t *)glorp_malloc((size_t)(n + 4) * sizeof(int32_t));
    res.edges2 = (int32_t *)glorp_malloc((size_t)(n + 4) * sizeof(int32_t));
    res.len1 = 0;
    res.len2 = 0;

    if (!extract_path_dfs(s, t, sub_head, sub_to, sub_eid, sub_next, arc_used, res.edges1, &res.len1, n + 2)) {
        return res;
    }
    if (!extract_path_dfs(s, t, sub_head, sub_to, sub_eid, sub_next, arc_used, res.edges2, &res.len2, n + 2)) {
        return res;
    }

    res.total_cost = 2 * d1[t] + d2[t];
    res.feasible = true;
    res.verified = verify_disjoint_result(g, s, t, &res, false);
    return res;
}

DisjointPairResult suurballe_vertex_disjoint(const Graph *g, int32_t s, int32_t t) {
    int32_t n = g->n;
    int32_t m = g->m;
    Graph *sg = graph_create(2 * n, m + n);

    // Track mapping from split edge index back to original edge index (-1 for internal vertex-split edges)
    int32_t *orig_map = (int32_t *)glorp_malloc((size_t)(m + n) * sizeof(int32_t));

    for (int32_t v = 0; v < n; v++) {
        if (v == s || v == t) continue;
        orig_map[sg->m] = -1;
        graph_add_edge(sg, 2 * v, 2 * v + 1, 0);
    }
    for (int32_t e = 0; e < m; e++) {
        orig_map[sg->m] = e;
        graph_add_edge(sg, 2 * g->edges[e].u + 1, 2 * g->edges[e].v, g->edges[e].w);
    }

    DisjointPairResult sres = suurballe_edge_disjoint(sg, 2 * s + 1, 2 * t);
    if (!sres.feasible || !sres.verified) {
        sres.feasible = false;
        sres.verified = false;
        return sres;
    }

    DisjointPairResult res;
    res.edges1 = (int32_t *)glorp_malloc((size_t)(n + 4) * sizeof(int32_t));
    res.edges2 = (int32_t *)glorp_malloc((size_t)(n + 4) * sizeof(int32_t));
    res.len1 = 0;
    res.len2 = 0;
    for (int32_t i = 0; i < sres.len1; i++) {
        int32_t oe = orig_map[sres.edges1[i]];
        if (oe >= 0) res.edges1[res.len1++] = oe;
    }
    for (int32_t i = 0; i < sres.len2; i++) {
        int32_t oe = orig_map[sres.edges2[i]];
        if (oe >= 0) res.edges2[res.len2++] = oe;
    }
    res.total_cost = sres.total_cost;
    res.p1_cost = sres.p1_cost;
    res.greedy_two_cost = INF_COST;
    res.feasible = true;
    res.verified = verify_disjoint_result(g, s, t, &res, true);
    return res;
}

bool verify_disjoint_result(
    const Graph *g,
    int32_t s,
    int32_t t,
    const DisjointPairResult *res,
    bool check_vertex_disjoint
) {
    if (!res->feasible || res->len1 <= 0 || res->len2 <= 0) return false;

    bool *used_edge = (bool *)glorp_calloc((size_t)g->m, sizeof(bool));
    bool *used_vert = (bool *)glorp_calloc((size_t)g->n, sizeof(bool));

    int64_t sum_cost = 0;
    for (int32_t p = 0; p < 2; p++) {
        const int32_t *edges = (p == 0) ? res->edges1 : res->edges2;
        int32_t len = (p == 0) ? res->len1 : res->len2;
        int32_t cur = s;
        for (int32_t i = 0; i < len; i++) {
            int32_t eid = edges[i];
            if (eid < 0 || eid >= g->m) return false;
            if (used_edge[eid]) return false;
            used_edge[eid] = true;

            if (g->edges[eid].u != cur) return false;
            int32_t nxt = g->edges[eid].v;
            if (check_vertex_disjoint && nxt != t) {
                if (used_vert[nxt]) return false;
                used_vert[nxt] = true;
            }
            sum_cost += g->edges[eid].w;
            cur = nxt;
        }
        if (cur != t) return false;
    }

    return sum_cost == res->total_cost;
}
