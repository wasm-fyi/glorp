#include "mcmf.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

#define INF_COST ((int64_t)1 << 56)

typedef struct {
    int64_t dist;
    uint32_t node;
} HeapNode;

static void heap_sift_up(HeapNode *h, uint32_t idx) {
    if (idx == 0) return;
    uint32_t p = (idx - 1) >> 1;
    if (h[idx].dist < h[p].dist) {
        HeapNode t = h[idx];
        h[idx] = h[p];
        h[p] = t;
        __attribute__((musttail))
        return heap_sift_up(h, p);
    }
}

static void heap_sift_down(HeapNode *h, uint32_t sz, uint32_t idx) {
    uint32_t l = (idx << 1) + 1;
    if (l >= sz) return;
    uint32_t best = l;
    uint32_t r = l + 1;
    if (r < sz && h[r].dist < h[l].dist) best = r;
    if (h[best].dist < h[idx].dist) {
        HeapNode t = h[idx];
        h[idx] = h[best];
        h[best] = t;
        __attribute__((musttail))
        return heap_sift_down(h, sz, best);
    }
}

FlowNet net_create(uint32_t n, uint32_t max_directed_edges) {
    FlowNet net;
    net.n = n;
    net.edge_cnt = 0;
    net.edge_cap = max_directed_edges * 2 + 4;
    net.head = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    for (uint32_t i = 0; i < n; i++) net.head[i] = UINT32_MAX;
    net.edges = (ResidualEdge *)malloc((size_t)net.edge_cap * sizeof(ResidualEdge));
    return net;
}

void net_add_edge(FlowNet *net, uint32_t u, uint32_t v, int32_t cap, int32_t cost) {
    uint32_t fwd = net->edge_cnt++;
    uint32_t rev = net->edge_cnt++;
    net->edges[fwd] = (ResidualEdge){u, v, cap, 0, cost, net->head[u]};
    net->head[u] = fwd;
    net->edges[rev] = (ResidualEdge){v, u, 0, 0, -cost, net->head[v]};
    net->head[v] = rev;
}

static int spfa_check_and_potentials(const FlowNet *net, uint32_t start, int64_t *pi, int seed_all) {
    uint32_t n = net->n;
    uint32_t cap = n + 1;
    uint32_t *q = (uint32_t *)malloc((size_t)cap * sizeof(uint32_t));
    uint8_t *inq = (uint8_t *)calloc((size_t)n, 1);
    uint32_t *cnt = (uint32_t *)calloc((size_t)n, sizeof(uint32_t));
    uint32_t qh = 0, qt = 0;

    if (seed_all) {
        for (uint32_t i = 0; i < n; i++) {
            pi[i] = 0;
            inq[i] = 1;
            q[qt++] = i;
            if (qt == cap) qt = 0;
        }
    } else {
        for (uint32_t i = 0; i < n; i++) pi[i] = INF_COST;
        pi[start] = 0;
        inq[start] = 1;
        q[qt++] = start;
    }

    int has_neg_cycle = 0;
    while (qh != qt) {
        uint32_t u = q[qh++];
        if (qh == cap) qh = 0;
        inq[u] = 0;
        for (uint32_t ei = net->head[u]; ei != UINT32_MAX; ei = net->edges[ei].next) {
            const ResidualEdge *e = &net->edges[ei];
            if (e->cap > e->flow) {
                int64_t nd = pi[u] + (int64_t)e->cost;
                if (nd < pi[e->to]) {
                    pi[e->to] = nd;
                    cnt[e->to] = cnt[u] + 1;
                    if (cnt[e->to] >= n) {
                        has_neg_cycle = 1;
                        goto done;
                    }
                    if (!inq[e->to]) {
                        inq[e->to] = 1;
                        q[qt++] = e->to;
                        if (qt == cap) qt = 0;
                    }
                }
            }
        }
    }

done:
    free(q);
    free(inq);
    free(cnt);
    return has_neg_cycle;
}

static uint32_t simd_count_saturated(const ResidualEdge *edges, uint32_t edge_cnt) {
    v128_t v_zero = wasm_i32x4_splat(0);
    v128_t v_one = wasm_i32x4_splat(1);
    v128_t v_acc = wasm_i32x4_splat(0);

    uint32_t i = 0;
    for (; i + 8 <= edge_cnt; i += 8) {
        // Forward edges are at even indices: i, i+2, i+4, i+6
        v128_t cap = wasm_i32x4_make(edges[i].cap, edges[i + 2].cap, edges[i + 4].cap, edges[i + 6].cap);
        v128_t flw = wasm_i32x4_make(edges[i].flow, edges[i + 2].flow, edges[i + 4].flow, edges[i + 6].flow);
        v128_t pos = wasm_i32x4_gt(cap, v_zero);
        v128_t sat = wasm_i32x4_eq(cap, flw);
        v128_t mask = wasm_v128_and(pos, sat);
        v_acc = wasm_i32x4_add(v_acc, wasm_i32x4_relaxed_laneselect(v_one, v_zero, mask));
    }
    int32_t arr[4];
    wasm_v128_store((v128_t *)arr, v_acc);
    uint32_t sat_cnt = (uint32_t)(arr[0] + arr[1] + arr[2] + arr[3]);
    for (; i < edge_cnt; i += 2) {
        if (edges[i].cap > 0 && edges[i].cap == edges[i].flow) sat_cnt++;
    }
    return sat_cnt;
}

McmfReport solve_mcmf_ssp(FlowNet *net, uint32_t source, uint32_t sink, int64_t max_demand) {
    uint32_t n = net->n;
    int64_t *pi = (int64_t *)malloc((size_t)n * sizeof(int64_t));
    int64_t *dist = (int64_t *)malloc((size_t)n * sizeof(int64_t));
    uint32_t *pv = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    uint32_t *pe = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    HeapNode *heap = (HeapNode *)malloc((size_t)(net->edge_cnt + n + 4) * sizeof(HeapNode));

    // Initial Johnson potentials via SPFA (handles negative edge costs)
    if (spfa_check_and_potentials(net, source, pi, 0)) __builtin_trap();

    int64_t total_flow = 0;
    int64_t total_cost = 0;
    uint32_t augment_steps = 0;

    while (total_flow < max_demand) {
        for (uint32_t i = 0; i < n; i++) dist[i] = INF_COST;
        dist[source] = 0;
        uint32_t hsz = 0;
        heap[hsz++] = (HeapNode){0, source};

        while (hsz > 0) {
            HeapNode top = heap[0];
            heap[0] = heap[--hsz];
            if (hsz > 0) heap_sift_down(heap, hsz, 0);

            uint32_t u = top.node;
            if (top.dist != dist[u]) continue;
            if (u == sink) break;

            for (uint32_t ei = net->head[u]; ei != UINT32_MAX; ei = net->edges[ei].next) {
                const ResidualEdge *e = &net->edges[ei];
                if (e->cap <= e->flow) continue;
                uint32_t v = e->to;
                if (pi[u] >= INF_COST || pi[v] >= INF_COST) continue;
                int64_t rc = (int64_t)e->cost + pi[u] - pi[v];
                if (rc < 0) __builtin_trap();
                int64_t nd = top.dist + rc;
                if (nd < dist[v]) {
                    dist[v] = nd;
                    pv[v] = u;
                    pe[v] = ei;
                    heap[hsz] = (HeapNode){nd, v};
                    heap_sift_up(heap, hsz);
                    hsz++;
                }
            }
        }

        if (dist[sink] >= INF_COST) break;

        int64_t sink_d = dist[sink];
        for (uint32_t v = 0; v < n; v++) {
            if (pi[v] < INF_COST) {
                pi[v] += (dist[v] < sink_d) ? dist[v] : sink_d;
            }
        }

        int64_t push = max_demand - total_flow;
        for (uint32_t v = sink; v != source; v = pv[v]) {
            const ResidualEdge *e = &net->edges[pe[v]];
            int64_t rem = (int64_t)(e->cap - e->flow);
            if (rem < push) push = rem;
        }

        int64_t path_cost = 0;
        for (uint32_t v = sink; v != source; v = pv[v]) {
            uint32_t ei = pe[v];
            net->edges[ei].flow += (int32_t)push;
            net->edges[ei ^ 1u].flow -= (int32_t)push;
            path_cost += (int64_t)net->edges[ei].cost;
        }
        total_flow += push;
        total_cost += push * path_cost;
        augment_steps++;
    }

    // Strict optimality & flow conservation audit
    int64_t *net_bal = (int64_t *)calloc((size_t)n, sizeof(int64_t));
    int64_t cost_check = 0;
    for (uint32_t ei = 0; ei < net->edge_cnt; ei += 2) {
        const ResidualEdge *fwd = &net->edges[ei];
        const ResidualEdge *rev = &net->edges[ei + 1];
        if (fwd->flow < 0 || fwd->flow > fwd->cap || rev->flow != -fwd->flow) {
            __builtin_trap();
        }
        net_bal[fwd->from] += fwd->flow;
        net_bal[fwd->to] -= fwd->flow;
        cost_check += (int64_t)fwd->flow * (int64_t)fwd->cost;
    }
    if (net_bal[source] != total_flow || net_bal[sink] != -total_flow || cost_check != total_cost) {
        __builtin_trap();
    }
    for (uint32_t v = 0; v < n; v++) {
        if (v != source && v != sink && net_bal[v] != 0) __builtin_trap();
    }

    // Verify zero negative-cost residual cycles exist in the final residual graph
    int64_t *audit_pi = (int64_t *)malloc((size_t)n * sizeof(int64_t));
    if (spfa_check_and_potentials(net, 0, audit_pi, 1)) __builtin_trap();

    uint32_t sat = simd_count_saturated(net->edges, net->edge_cnt);
    uint64_t digest = XXH64(net->edges, (size_t)net->edge_cnt * sizeof(ResidualEdge), 0x243f6a8885a308d3ULL);
    digest = XXH64(pi, (size_t)n * sizeof(int64_t), digest);

    free(pi);
    free(dist);
    free(pv);
    free(pe);
    free(heap);
    free(net_bal);
    free(audit_pi);

    return (McmfReport){
        .total_flow = total_flow,
        .total_cost = total_cost,
        .augment_steps = augment_steps,
        .saturated_edges = sat,
        .digest = digest,
    };
}
