#include "oracle.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

static constexpr int32_t INF_DIST = 0x3f3f3f3f;

struct HeapNode {
    int32_t dist;
    int32_t v;
};

__attribute__((noinline))
static void sift_down_tail(HeapNode *h, int32_t len, int32_t idx) {
    int32_t l = idx * 2 + 1;
    int32_t r = l + 1;
    int32_t best = idx;
    if (l < len && h[l].dist < h[best].dist) best = l;
    if (r < len && h[r].dist < h[best].dist) best = r;
    if (best == idx) return;
    HeapNode tmp = h[idx];
    h[idx] = h[best];
    h[best] = tmp;
    __attribute__((musttail)) return sift_down_tail(h, len, best);
}

static inline void heap_push(HeapNode *h, int32_t *len, int32_t v, int32_t d) {
    int32_t idx = (*len)++;
    h[idx] = {d, v};
    while (idx > 0) {
        int32_t p = (idx - 1) >> 1;
        if (h[p].dist <= h[idx].dist) break;
        HeapNode tmp = h[p];
        h[p] = h[idx];
        h[idx] = tmp;
        idx = p;
    }
}

static inline HeapNode heap_pop(HeapNode *h, int32_t *len) {
    HeapNode top = h[0];
    int32_t nlen = --(*len);
    if (nlen > 0) {
        h[0] = h[nlen];
        sift_down_tail(h, nlen, 0);
    }
    return top;
}

GraphCSR build_csr(int32_t n, const Edge *edges, int32_t m) {
    int32_t *deg = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n), sizeof(int32_t)));
    for (int32_t i = 0; i < m; ++i) {
        deg[edges[i].u]++;
        deg[edges[i].v]++;
    }
    int32_t *head = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n + 1) * sizeof(int32_t)));
    head[0] = 0;
    for (int32_t i = 0; i < n; ++i) head[i + 1] = head[i] + deg[i];
    AdjEdge *adj = static_cast<AdjEdge *>(glorp_malloc(static_cast<size_t>(2 * m) * sizeof(AdjEdge)));
    int32_t *cur = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; ++i) cur[i] = head[i];
    for (int32_t i = 0; i < m; ++i) {
        int32_t u = edges[i].u;
        int32_t v = edges[i].v;
        int32_t w = edges[i].w;
        adj[cur[u]++] = {v, w, i};
        adj[cur[v]++] = {u, w, i};
    }
    glorp_free(deg);
    glorp_free(cur);
    return {n, m, edges, head, adj};
}

void single_source_dijkstra(const GraphCSR &g, int32_t src, const uint8_t *edge_mask, int32_t *out_dist) {
    for (int32_t i = 0; i < g.n; ++i) out_dist[i] = INF_DIST;
    HeapNode *heap = static_cast<HeapNode *>(glorp_malloc(static_cast<size_t>(g.m * 2 + g.n + 8) * sizeof(HeapNode)));
    int32_t hlen = 0;
    out_dist[src] = 0;
    heap_push(heap, &hlen, src, 0);
    while (hlen > 0) {
        HeapNode cur = heap_pop(heap, &hlen);
        if (cur.dist != out_dist[cur.v]) continue;
        for (int32_t ei = g.head[cur.v]; ei < g.head[cur.v + 1]; ++ei) {
            const AdjEdge &e = g.adj[ei];
            if (edge_mask && !edge_mask[e.eid]) continue;
            int32_t nd = cur.dist + e.w;
            if (nd < out_dist[e.to]) {
                out_dist[e.to] = nd;
                heap_push(heap, &hlen, e.to, nd);
            }
        }
    }
    glorp_free(heap);
}

static inline uint32_t hash_vw(uint64_t key) {
    uint64_t h = XXH64(&key, sizeof(key), 0x9e3779b97f4a7c15ULL);
    return static_cast<uint32_t>(h ^ (h >> 32));
}

void TZOracle::insert_bunch(int32_t v, int32_t w, int32_t d) {
    uint64_t key = (static_cast<uint64_t>(static_cast<uint32_t>(v)) << 32) |
                   static_cast<uint64_t>(static_cast<uint32_t>(w));
    uint32_t pos = hash_vw(key) & table_mask_;
    while (table_[pos].key != UINT64_MAX) {
        if (table_[pos].key == key) {
            if (d < table_[pos].dist) table_[pos].dist = d;
            return;
        }
        pos = (pos + 1) & table_mask_;
    }
    table_[pos].key = key;
    table_[pos].dist = d;
    bunch_count_++;
}

bool TZOracle::lookup_bunch(int32_t v, int32_t w, int32_t *out_d) const {
    uint64_t key = (static_cast<uint64_t>(static_cast<uint32_t>(v)) << 32) |
                   static_cast<uint64_t>(static_cast<uint32_t>(w));
    uint32_t pos = hash_vw(key) & table_mask_;
    while (table_[pos].key != UINT64_MAX) {
        if (table_[pos].key == key) {
            *out_d = table_[pos].dist;
            return true;
        }
        pos = (pos + 1) & table_mask_;
    }
    return false;
}

void TZOracle::build(const GraphCSR &g, int32_t k, uint64_t seed) {
    n_ = g.n;
    k_ = k;
    bunch_count_ = 0;
    spanner_edges_ = 0;

    p_ = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(k * n_) * sizeof(int32_t)));
    delta_ = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>((k + 1) * n_) * sizeof(int32_t)));
    spanner_edge_mask_ = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(g.m), 1));

    // Power-of-two open-addressed bunch hash table
    uint32_t cap = 4096;
    uint32_t target_cap = static_cast<uint32_t>(k * n_ * 16);
    while (cap < target_cap) cap <<= 1;
    table_mask_ = cap - 1;
    table_ = static_cast<BunchSlot *>(glorp_malloc(static_cast<size_t>(cap) * sizeof(BunchSlot)));
    for (uint32_t i = 0; i < cap; ++i) {
        table_[i].key = UINT64_MAX;
        table_[i].dist = INF_DIST;
    }

    // Hierarchical landmark sets A_0 = V >= A_1 >= ... >= A_{k-1}
    uint8_t *level_of = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(n_), 1));
    uint64_t rng = seed;
    // Approximate n^{-1/k} sampling threshold in [0..10000)
    uint64_t thresh = (k == 2) ? 1000ULL : 2200ULL;
    for (int32_t i = 0; i < n_; ++i) {
        uint8_t lv = 0;
        while (lv + 1 < k) {
            if ((glorp_splitmix64(&rng) % 10000ULL) < thresh) {
                lv++;
            } else {
                break;
            }
        }
        level_of[i] = lv;
    }
    // Guarantee at least 2 top-level landmarks in A_{k-1}
    level_of[0] = static_cast<uint8_t>(k - 1);
    if (n_ > 1) level_of[n_ / 2] = static_cast<uint8_t>(k - 1);

    for (int32_t v = 0; v < n_; ++v) delta_[k * n_ + v] = INF_DIST;

    HeapNode *heap = static_cast<HeapNode *>(glorp_malloc(static_cast<size_t>(g.m * 2 + n_ + 8) * sizeof(HeapNode)));
    int32_t *dist_tmp = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n_) * sizeof(int32_t)));
    int32_t *pred_eid = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n_) * sizeof(int32_t)));
    int32_t *touched = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n_) * sizeof(int32_t)));
    for (int32_t v = 0; v < n_; ++v) dist_tmp[v] = INF_DIST;

    // Multi-source Dijkstra for each A_i to compute delta[i][v] and p[i][v]
    for (int32_t i = k - 1; i >= 0; --i) {
        int32_t *di = &delta_[i * n_];
        int32_t *pi = &p_[i * n_];
        int32_t hlen = 0;
        for (int32_t v = 0; v < n_; ++v) {
            if (level_of[v] >= i) {
                di[v] = 0;
                pi[v] = v;
                heap_push(heap, &hlen, v, 0);
            } else {
                di[v] = INF_DIST;
                pi[v] = -1;
            }
        }
        while (hlen > 0) {
            HeapNode cur = heap_pop(heap, &hlen);
            if (cur.dist != di[cur.v]) continue;
            for (int32_t ei = g.head[cur.v]; ei < g.head[cur.v + 1]; ++ei) {
                const AdjEdge &e = g.adj[ei];
                int32_t nd = cur.dist + e.w;
                if (nd < di[e.to]) {
                    di[e.to] = nd;
                    pi[e.to] = pi[cur.v];
                    heap_push(heap, &hlen, e.to, nd);
                }
            }
        }
    }

    // Build clusters C(w) and bunches B(v) + extract spanner edges
    for (int32_t i = 0; i < k; ++i) {
        const int32_t *next_delta = &delta_[(i + 1) * n_];
        for (int32_t w = 0; w < n_; ++w) {
            if (level_of[w] != i && !(i == k - 1 && level_of[w] >= i)) {
                // In TZ, w in A_i \ A_{i+1} builds cluster C(w) bounded by delta_{i+1}(v)
                if (level_of[w] < i) continue;
            }
            if (i < k - 1 && level_of[w] > i) {
                // Still processed at its highest level, wait: in TZ, C(w) uses delta_{i+1}(v) ONLY for w in A_i \ A_{i+1},
                // OR we can insert for every i where level_of[w] >= i if d(w,v) < delta_{i+1}(v).
                // Processing w at all levels <= level_of[w] guarantees every w in A_i enters B(v) whenever d(w,v) < delta_{i+1}(v).
            }
            if (level_of[w] < i) continue;

            int32_t hlen = 0;
            int32_t touched_cnt = 0;
            dist_tmp[w] = 0;
            pred_eid[w] = -1;
            touched[touched_cnt++] = w;
            heap_push(heap, &hlen, w, 0);

            while (hlen > 0) {
                HeapNode cur = heap_pop(heap, &hlen);
                int32_t v = cur.v;
                if (cur.dist != dist_tmp[v]) continue;
                if (cur.dist >= next_delta[v]) continue;

                insert_bunch(v, w, cur.dist);
                if (pred_eid[v] >= 0 && !spanner_edge_mask_[pred_eid[v]]) {
                    spanner_edge_mask_[pred_eid[v]] = 1;
                    spanner_edges_++;
                }

                for (int32_t ei = g.head[v]; ei < g.head[v + 1]; ++ei) {
                    const AdjEdge &e = g.adj[ei];
                    int32_t nd = cur.dist + e.w;
                    if (nd < next_delta[e.to] && nd < dist_tmp[e.to]) {
                        if (dist_tmp[e.to] == INF_DIST) {
                            touched[touched_cnt++] = e.to;
                        }
                        dist_tmp[e.to] = nd;
                        pred_eid[e.to] = e.eid;
                        heap_push(heap, &hlen, e.to, nd);
                    }
                }
            }
            for (int32_t ti = 0; ti < touched_cnt; ++ti) {
                dist_tmp[touched[ti]] = INF_DIST;
            }
        }
    }

    glorp_free(level_of);
    glorp_free(heap);
    glorp_free(dist_tmp);
    glorp_free(pred_eid);
    glorp_free(touched);
}

int32_t TZOracle::query(int32_t u, int32_t v) const {
    if (u == v) return 0;
    int32_t w = u;
    int32_t i = 0;
    int32_t d_vw = INF_DIST;
    while (!lookup_bunch(v, w, &d_vw)) {
        i++;
        if (i >= k_) return INF_DIST;
        int32_t tmp = u;
        u = v;
        v = tmp;
        w = p_[i * n_ + u];
        if (w < 0) return INF_DIST;
    }
    int32_t d_uw = delta_[i * n_ + u];
    return d_uw + d_vw;
}
