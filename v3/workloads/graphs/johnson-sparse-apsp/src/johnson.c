#include "johnson.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

#define INF_DIST ((int64_t)1 << 58)

typedef struct {
    int64_t dist;
    uint32_t node;
} HeapItem;

static void heap_sift_up(HeapItem *heap, uint32_t idx) {
    if (idx == 0) return;
    uint32_t parent = (idx - 1) >> 1;
    if (heap[idx].dist < heap[parent].dist) {
        HeapItem tmp = heap[idx];
        heap[idx] = heap[parent];
        heap[parent] = tmp;
        __attribute__((musttail))
        return heap_sift_up(heap, parent);
    }
}

static void heap_sift_down(HeapItem *heap, uint32_t size, uint32_t idx) {
    uint32_t left = (idx << 1) + 1;
    if (left >= size) return;
    uint32_t best = left;
    uint32_t right = left + 1;
    if (right < size && heap[right].dist < heap[left].dist) {
        best = right;
    }
    if (heap[best].dist < heap[idx].dist) {
        HeapItem tmp = heap[idx];
        heap[idx] = heap[best];
        heap[best] = tmp;
        __attribute__((musttail))
        return heap_sift_down(heap, size, best);
    }
}

SparseGraph build_sparse_graph(uint32_t n, const WeightedDirEdge *edges, uint32_t m) {
    SparseGraph g;
    g.n = n;
    g.m = m;
    g.head = (uint32_t *)calloc((size_t)(n + 1), sizeof(uint32_t));
    g.to = (uint32_t *)malloc((size_t)(m > 0 ? m : 1) * sizeof(uint32_t));
    g.w = (int32_t *)malloc((size_t)(m > 0 ? m : 1) * sizeof(int32_t));

    for (uint32_t i = 0; i < m; i++) {
        g.head[edges[i].u + 1]++;
    }
    for (uint32_t i = 1; i <= n; i++) {
        g.head[i] += g.head[i - 1];
    }

    uint32_t *cur = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    memcpy(cur, g.head, (size_t)n * sizeof(uint32_t));
    for (uint32_t i = 0; i < m; i++) {
        uint32_t pos = cur[edges[i].u]++;
        g.to[pos] = edges[i].v;
        g.w[pos] = edges[i].w;
    }
    free(cur);
    return g;
}

static int spfa_potentials(const SparseGraph *g, int64_t *h) {
    uint32_t n = g->n;
    uint32_t cap = n + 1;
    uint32_t *queue = (uint32_t *)malloc((size_t)cap * sizeof(uint32_t));
    uint8_t *in_q = (uint8_t *)malloc((size_t)n);
    uint32_t *cnt = (uint32_t *)calloc((size_t)n, sizeof(uint32_t));

    uint32_t qh = 0, qt = 0;
    for (uint32_t i = 0; i < n; i++) {
        h[i] = 0;
        in_q[i] = 1;
        queue[qt++] = i;
        if (qt == cap) qt = 0;
    }

    int neg_cycle = 0;
    while (qh != qt) {
        uint32_t u = queue[qh++];
        if (qh == cap) qh = 0;
        in_q[u] = 0;

        int64_t hu = h[u];
        for (uint32_t ei = g->head[u]; ei < g->head[u + 1]; ei++) {
            uint32_t v = g->to[ei];
            int64_t cand = hu + (int64_t)g->w[ei];
            if (cand < h[v]) {
                h[v] = cand;
                cnt[v] = cnt[u] + 1;
                if (cnt[v] >= n) {
                    neg_cycle = 1;
                    goto done;
                }
                if (!in_q[v]) {
                    in_q[v] = 1;
                    queue[qt++] = v;
                    if (qt == cap) qt = 0;
                }
            }
        }
    }

done:
    free(queue);
    free(in_q);
    free(cnt);
    return neg_cycle;
}

static uint32_t simd_row_stats(const int32_t *clamped_row, uint32_t n, int32_t *out_max) {
    v128_t v_inf = wasm_i32x4_splat(0x3fffffff);
    v128_t v_zero = wasm_i32x4_splat(0);
    v128_t v_one = wasm_i32x4_splat(1);
    v128_t v_max = wasm_i32x4_splat(INT32_MIN);
    v128_t v_cnt = wasm_i32x4_splat(0);

    uint32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t d = wasm_v128_load((const v128_t *)(clamped_row + i));
        v128_t fin = wasm_i32x4_lt(d, v_inf);
        v_cnt = wasm_i32x4_add(v_cnt, wasm_i32x4_relaxed_laneselect(v_one, v_zero, fin));
        v128_t cand = wasm_i32x4_relaxed_laneselect(d, v_max, fin);
        v128_t gt = wasm_i32x4_gt(cand, v_max);
        v_max = wasm_i32x4_relaxed_laneselect(cand, v_max, gt);
    }

    int32_t cnt_arr[4];
    int32_t max_arr[4];
    wasm_v128_store((v128_t *)cnt_arr, v_cnt);
    wasm_v128_store((v128_t *)max_arr, v_max);

    uint32_t reach = (uint32_t)(cnt_arr[0] + cnt_arr[1] + cnt_arr[2] + cnt_arr[3]);
    int32_t best = INT32_MIN;
    for (int j = 0; j < 4; j++) {
        if (max_arr[j] > best) best = max_arr[j];
    }
    for (; i < n; i++) {
        int32_t d = clamped_row[i];
        if (d < 0x3fffffff) {
            reach++;
            if (d > best) best = d;
        }
    }
    *out_max = best;
    return reach;
}

JohnsonReport solve_johnson_apsp(const SparseGraph *g) {
    uint32_t n = g->n;
    uint32_t m = g->m;
    int64_t *h = (int64_t *)malloc((size_t)n * sizeof(int64_t));

    if (spfa_potentials(g, h)) {
        uint64_t digest = XXH64(h, (size_t)n * sizeof(int64_t), 0xdeadbeefULL);
        free(h);
        return (JohnsonReport){
            .has_negative_cycle = 1,
            .reachable_pairs = 0,
            .diameter = 0,
            .min_dist = 0,
            .sum_hash = 0,
            .digest = digest,
        };
    }

    int64_t *rw = (int64_t *)malloc((size_t)(m > 0 ? m : 1) * sizeof(int64_t));
    for (uint32_t u = 0; u < n; u++) {
        for (uint32_t ei = g->head[u]; ei < g->head[u + 1]; ei++) {
            uint32_t v = g->to[ei];
            int64_t w_prime = (int64_t)g->w[ei] + h[u] - h[v];
            if (w_prime < 0) __builtin_trap();
            rw[ei] = w_prime;
        }
    }

    int64_t *dist = (int64_t *)malloc((size_t)n * sizeof(int64_t));
    int64_t *true_row = (int64_t *)malloc((size_t)n * sizeof(int64_t));
    int32_t *clamped_row = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    HeapItem *heap = (HeapItem *)malloc((size_t)(m + n + 4) * sizeof(HeapItem));

    uint32_t reachable_pairs = 0;
    int64_t diameter = INT64_MIN;
    int64_t min_dist = INT64_MAX;
    uint64_t sum_hash = 0;
    uint64_t digest = 0x517cc1b727220a95ULL;

    for (uint32_t s = 0; s < n; s++) {
        for (uint32_t i = 0; i < n; i++) dist[i] = INF_DIST;
        dist[s] = 0;

        uint32_t heap_sz = 0;
        heap[heap_sz++] = (HeapItem){0, s};

        while (heap_sz > 0) {
            HeapItem top = heap[0];
            heap[0] = heap[--heap_sz];
            if (heap_sz > 0) heap_sift_down(heap, heap_sz, 0);

            uint32_t u = top.node;
            if (top.dist != dist[u]) continue;

            for (uint32_t ei = g->head[u]; ei < g->head[u + 1]; ei++) {
                uint32_t v = g->to[ei];
                int64_t nd = top.dist + rw[ei];
                if (nd < dist[v]) {
                    dist[v] = nd;
                    heap[heap_sz] = (HeapItem){nd, v};
                    heap_sift_up(heap, heap_sz);
                    heap_sz++;
                }
            }
        }

        // Unweight distances and verify shortest-path optimality on every edge
        int64_t hs = h[s];
        for (uint32_t v = 0; v < n; v++) {
            if (dist[v] < INF_DIST) {
                int64_t d = dist[v] - hs + h[v];
                true_row[v] = d;
                if (d < min_dist) min_dist = d;
                sum_hash += (uint64_t)(d * (int64_t)(s + 1) ^ (int64_t)(v + 17));
                clamped_row[v] = (d > 0x3ffffffe) ? 0x3ffffffe : (d < -0x3ffffffe ? -0x3ffffffe : (int32_t)d);
            } else {
                true_row[v] = INF_DIST;
                clamped_row[v] = 0x3fffffff;
            }
        }

        for (uint32_t u = 0; u < n; u++) {
            if (true_row[u] >= INF_DIST) continue;
            for (uint32_t ei = g->head[u]; ei < g->head[u + 1]; ei++) {
                uint32_t v = g->to[ei];
                if (true_row[v] > true_row[u] + (int64_t)g->w[ei]) {
                    __builtin_trap();
                }
            }
        }

        int32_t row_max = INT32_MIN;
        reachable_pairs += simd_row_stats(clamped_row, n, &row_max);
        if ((int64_t)row_max > diameter) diameter = (int64_t)row_max;
        digest = XXH64(true_row, (size_t)n * sizeof(int64_t), digest);
    }

    free(h);
    free(rw);
    free(dist);
    free(true_row);
    free(clamped_row);
    free(heap);

    return (JohnsonReport){
        .has_negative_cycle = 0,
        .reachable_pairs = reachable_pairs,
        .diameter = diameter,
        .min_dist = min_dist,
        .sum_hash = sum_hash,
        .digest = digest,
    };
}
