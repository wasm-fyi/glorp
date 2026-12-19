#include "spanner.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static void sort_edges(SpannerEdge *arr, SpannerEdge *tmp, int32_t left, int32_t right) {
    if (right - left <= 1) return;
    int32_t mid = left + (right - left) / 2;
    sort_edges(arr, tmp, left, mid);
    sort_edges(arr, tmp, mid, right);
    int32_t i = left, j = mid, k = left;
    while (i < mid && j < right) {
        bool take_left = (arr[i].w < arr[j].w) ||
            (arr[i].w == arr[j].w && (arr[i].u < arr[j].u || (arr[i].u == arr[j].u && arr[i].v < arr[j].v)));
        tmp[k++] = take_left ? arr[i++] : arr[j++];
    }
    while (i < mid) tmp[k++] = arr[i++];
    while (j < right) tmp[k++] = arr[j++];
    for (int32_t p = left; p < right; p++) arr[p] = tmp[p];
}

MetricGraph *gen_euclidean_graph(int32_t n, float max_radius, uint64_t seed) {
    float *px = (float *)glorp_malloc((size_t)(n + 4) * sizeof(float));
    float *py = (float *)glorp_malloc((size_t)(n + 4) * sizeof(float));

    uint64_t rng = seed;
    for (int32_t i = 0; i < n; i++) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        // Mix clustered hotspots + uniform spread
        float cx = (float)(i & 3) * 28.0f;
        float cy = (float)((i >> 2) & 3) * 28.0f;
        float ox = (float)(r1 & 0xFFFFu) * (1.0f / 65535.0f) * 32.0f;
        float oy = (float)(r2 & 0xFFFFu) * (1.0f / 65535.0f) * 32.0f;
        px[i] = cx + ox;
        py[i] = cy + oy;
    }

    int32_t max_e = (n * (n - 1)) / 2;
    SpannerEdge *edges = (SpannerEdge *)glorp_malloc((size_t)max_e * sizeof(SpannerEdge));
    int32_t ec = 0;
    float r2_lim = max_radius * max_radius;

    // Vectorized 4-way squared Euclidean distance evaluation via Wasm SIMD128
    for (int32_t i = 0; i < n; i++) {
        v128_t xi = wasm_f32x4_splat(px[i]);
        v128_t yi = wasm_f32x4_splat(py[i]);
        int32_t j = i + 1;
        for (; j + 4 <= n; j += 4) {
            v128_t xj = wasm_v128_load(px + j);
            v128_t yj = wasm_v128_load(py + j);
            v128_t dx = wasm_f32x4_sub(xi, xj);
            v128_t dy = wasm_f32x4_sub(yi, yj);
            v128_t d2 = wasm_f32x4_add(wasm_f32x4_mul(dx, dx), wasm_f32x4_mul(dy, dy));
            v128_t dist = wasm_f32x4_sqrt(d2);
            float d2_arr[4];
            float dist_arr[4];
            wasm_v128_store(d2_arr, d2);
            wasm_v128_store(dist_arr, dist);
            for (int lane = 0; lane < 4; lane++) {
                if (max_radius <= 0.0f || d2_arr[lane] <= r2_lim) {
                    edges[ec++] = (SpannerEdge){ i, j + lane, dist_arr[lane] };
                }
            }
        }
        for (; j < n; j++) {
            float dx = px[i] - px[j];
            float dy = py[i] - py[j];
            float d2 = dx * dx + dy * dy;
            if (max_radius <= 0.0f || d2 <= r2_lim) {
                edges[ec++] = (SpannerEdge){ i, j, sqrtf(d2) };
            }
        }
    }

    MetricGraph *g = (MetricGraph *)glorp_malloc(sizeof(MetricGraph));
    g->n = n;
    g->m = ec;
    g->edges = edges;
    return g;
}

typedef struct {
    int32_t to;
    int32_t next;
    float w;
} AdjEdge;

typedef struct {
    int32_t v;
    float d;
} HeapNode;

typedef struct {
    HeapNode *data;
    int32_t size;
} MinHeap;

static inline void heap_push(MinHeap *h, int32_t v, float d) {
    int32_t idx = h->size++;
    while (idx > 0) {
        int32_t p = (idx - 1) >> 1;
        if (h->data[p].d <= d) break;
        h->data[idx] = h->data[p];
        idx = p;
    }
    h->data[idx] = (HeapNode){ v, d };
}

static inline HeapNode heap_pop(MinHeap *h) {
    HeapNode top = h->data[0];
    HeapNode last = h->data[--h->size];
    int32_t idx = 0;
    int32_t half = h->size >> 1;
    while (idx < half) {
        int32_t left = (idx << 1) + 1;
        int32_t right = left + 1;
        int32_t best = (right < h->size && h->data[right].d < h->data[left].d) ? right : left;
        if (last.d <= h->data[best].d) break;
        h->data[idx] = h->data[best];
        idx = best;
    }
    h->data[idx] = last;
    return top;
}

static int32_t dsu_find(int32_t *parent, int32_t x) {
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

static float bounded_dijkstra(
    const int32_t *head,
    const AdjEdge *adj,
    int32_t src,
    int32_t dst,
    float cutoff,
    float *dist,
    int32_t *seen_stamp,
    int32_t stamp,
    MinHeap *heap
) {
    const float INF = 1e30f;
    heap->size = 0;
    seen_stamp[src] = stamp;
    dist[src] = 0.0f;
    heap_push(heap, src, 0.0f);

    while (heap->size > 0) {
        HeapNode cur = heap_pop(heap);
        int32_t u = cur.v;
        if (cur.d > cutoff) {
            return INF;
        }
        if (u == dst) {
            return cur.d;
        }
        if (cur.d > dist[u]) continue;

        for (int32_t e = head[u]; e != -1; e = adj[e].next) {
            int32_t v = adj[e].to;
            float nd = cur.d + adj[e].w;
            if (nd <= cutoff && (seen_stamp[v] != stamp || nd < dist[v])) {
                seen_stamp[v] = stamp;
                dist[v] = nd;
                heap_push(heap, v, nd);
            }
        }
    }
    return INF;
}

SpannerResult build_greedy_t_spanner(const MetricGraph *g, float stretch_t) {
    int32_t n = g->n;
    int32_t m = g->m;

    SpannerEdge *sorted = (SpannerEdge *)glorp_malloc((size_t)m * sizeof(SpannerEdge));
    SpannerEdge *tmp = (SpannerEdge *)glorp_malloc((size_t)m * sizeof(SpannerEdge));
    for (int32_t i = 0; i < m; i++) sorted[i] = g->edges[i];
    sort_edges(sorted, tmp, 0, m);

    int32_t *head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *seen_stamp = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    float *dist = (float *)glorp_malloc((size_t)n * sizeof(float));
    for (int32_t i = 0; i < n; i++) head[i] = -1;

    AdjEdge *adj = (AdjEdge *)glorp_malloc((size_t)(2 * m) * sizeof(AdjEdge));
    SpannerEdge *kept = (SpannerEdge *)glorp_malloc((size_t)m * sizeof(SpannerEdge));
    HeapNode *heap_buf = (HeapNode *)glorp_malloc((size_t)(4 * n + 64) * sizeof(HeapNode));
    MinHeap heap = { heap_buf, 0 };

    // Also track Kruskal MST weight via DSU on the sorted edges
    int32_t *dsu = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) dsu[i] = i;
    double mst_w = 0.0;

    int32_t adj_cnt = 0;
    int32_t kept_cnt = 0;
    double spanner_w = 0.0;
    int32_t stamp = 1;

    for (int32_t i = 0; i < m; i++) {
        SpannerEdge e = sorted[i];
        int32_t ru = dsu_find(dsu, e.u);
        int32_t rv = dsu_find(dsu, e.v);
        if (ru != rv) {
            dsu[ru] = rv;
            mst_w += (double)e.w;
        }

        float cutoff = stretch_t * e.w;
        float sp_dist = bounded_dijkstra(head, adj, e.u, e.v, cutoff, dist, seen_stamp, stamp++, &heap);
        if (sp_dist > cutoff) {
            kept[kept_cnt++] = e;
            spanner_w += (double)e.w;

            adj[adj_cnt] = (AdjEdge){ e.v, head[e.u], e.w };
            head[e.u] = adj_cnt++;
            adj[adj_cnt] = (AdjEdge){ e.u, head[e.v], e.w };
            head[e.v] = adj_cnt++;
        }
    }

    return (SpannerResult){
        .n = n,
        .spanner_m = kept_cnt,
        .kept_edges = kept,
        .total_spanner_weight = spanner_w,
        .mst_weight = mst_w,
        .max_observed_stretch = 1.0,
    };
}

bool verify_spanner_stretch(const MetricGraph *g, const SpannerResult *res, float stretch_t, uint64_t *hash_out) {
    int32_t n = res->n;
    int32_t sm = res->spanner_m;

    int32_t *head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) head[i] = -1;
    AdjEdge *adj = (AdjEdge *)glorp_malloc((size_t)(2 * sm) * sizeof(AdjEdge));
    for (int32_t i = 0; i < sm; i++) {
        SpannerEdge e = res->kept_edges[i];
        adj[2 * i] = (AdjEdge){ e.v, head[e.u], e.w };
        head[e.u] = 2 * i;
        adj[2 * i + 1] = (AdjEdge){ e.u, head[e.v], e.w };
        head[e.v] = 2 * i + 1;
    }

    float *all_dist = (float *)glorp_malloc((size_t)(n * n) * sizeof(float));
    HeapNode *heap_buf = (HeapNode *)glorp_malloc((size_t)(4 * n + 64) * sizeof(HeapNode));
    MinHeap heap = { heap_buf, 0 };

    for (int32_t s = 0; s < n; s++) {
        float *row = all_dist + s * n;
        for (int32_t i = 0; i < n; i++) row[i] = 1e30f;
        row[s] = 0.0f;
        heap.size = 0;
        heap_push(&heap, s, 0.0f);
        while (heap.size > 0) {
            HeapNode cur = heap_pop(&heap);
            int32_t u = cur.v;
            if (cur.d > row[u]) continue;
            for (int32_t e = head[u]; e != -1; e = adj[e].next) {
                int32_t v = adj[e].to;
                float nd = cur.d + adj[e].w;
                if (nd < row[v]) {
                    row[v] = nd;
                    heap_push(&heap, v, nd);
                }
            }
        }
    }

    double max_stretch = 1.0;
    for (int32_t i = 0; i < g->m; i++) {
        SpannerEdge e = g->edges[i];
        if (e.w <= 1e-6f) continue;
        float d = all_dist[e.u * n + e.v];
        if (d > stretch_t * e.w + 1e-2f) {
            return false;
        }
        double st = (double)d / (double)e.w;
        if (st > max_stretch) max_stretch = st;
    }

    // Hash spanner edge indices & quantized shortest-path distances
    uint64_t h = *hash_out;
    h = glorp_fnv1a64_u64(h, (uint64_t)res->spanner_m);
    for (int32_t i = 0; i < sm; i++) {
        uint64_t qw = (uint64_t)(int32_t)(res->kept_edges[i].w * 1000.0f + 0.5f);
        uint64_t packed = ((uint64_t)(uint32_t)res->kept_edges[i].u << 40) |
                          ((uint64_t)(uint32_t)res->kept_edges[i].v << 16) |
                          (qw & 0xFFFFu);
        h = glorp_fnv1a64_u64(h, packed);
    }
    h = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(max_stretch * 10000.0 + 0.5));
    *hash_out = h;
    return true;
}
