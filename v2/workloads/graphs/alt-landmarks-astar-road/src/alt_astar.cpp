#include "alt_astar.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>
#include <wasm_simd128.h>

namespace alt {

namespace {

struct RawEdge {
    int32_t u;
    int32_t v;
    int32_t w;
};

struct HeapItem {
    int32_t key;
    int32_t v;
};

struct MinHeap {
    HeapItem *buf;
    int32_t size;
    int32_t cap;

    void init(HeapItem *b, int32_t c) {
        buf = b;
        size = 0;
        cap = c;
    }

    void push(int32_t key, int32_t v) {
        if (size >= cap) return;
        int32_t i = size++;
        buf[i] = {key, v};
        while (i > 0) {
            int32_t p = (i - 1) >> 1;
            if (buf[p].key <= buf[i].key) break;
            HeapItem tmp = buf[p];
            buf[p] = buf[i];
            buf[i] = tmp;
            i = p;
        }
    }

    HeapItem pop() {
        HeapItem top = buf[0];
        buf[0] = buf[--size];
        int32_t i = 0;
        while (true) {
            int32_t l = i * 2 + 1;
            int32_t r = l + 1;
            int32_t s = i;
            if (l < size && buf[l].key < buf[s].key) s = l;
            if (r < size && buf[r].key < buf[s].key) s = r;
            if (s == i) break;
            HeapItem tmp = buf[i];
            buf[i] = buf[s];
            buf[s] = tmp;
            i = s;
        }
        return top;
    }
};

void dijkstra_all(const int32_t *head, const Edge *edges, int32_t n, int32_t src, int32_t *dist) {
    for (int32_t i = 0; i < n; i++) dist[i] = kInf;
    dist[src] = 0;

    HeapItem *hbuf = static_cast<HeapItem *>(glorp_malloc(static_cast<size_t>(n * 8) * sizeof(HeapItem)));
    MinHeap heap;
    heap.init(hbuf, n * 8);
    heap.push(0, src);

    while (heap.size > 0) {
        HeapItem cur = heap.pop();
        if (cur.key != dist[cur.v]) continue;
        int32_t e0 = head[cur.v];
        int32_t e1 = head[cur.v + 1];
        for (int32_t e = e0; e < e1; e++) {
            int32_t to = edges[e].to;
            int32_t nd = cur.key + edges[e].w;
            if (nd < dist[to]) {
                dist[to] = nd;
                heap.push(nd, to);
            }
        }
    }
    glorp_free(hbuf);
}

inline int32_t simd_alt_h(const LandmarkTable &lt, int32_t v, int32_t t) {
    const int32_t *from_v = lt.dist_from_l + static_cast<size_t>(v) * kNumLandmarks;
    const int32_t *from_t = lt.dist_from_l + static_cast<size_t>(t) * kNumLandmarks;
    const int32_t *to_v   = lt.dist_to_l   + static_cast<size_t>(v) * kNumLandmarks;
    const int32_t *to_t   = lt.dist_to_l   + static_cast<size_t>(t) * kNumLandmarks;

    v128_t best = wasm_i32x4_splat(0);
    for (int k = 0; k < kNumLandmarks; k += 4) {
        v128_t fv = wasm_v128_load(from_v + k);
        v128_t ft = wasm_v128_load(from_t + k);
        v128_t tv = wasm_v128_load(to_v + k);
        v128_t tt = wasm_v128_load(to_t + k);

        v128_t lb1 = wasm_i32x4_sub(ft, fv); // d(L, t) - d(L, v) <= d(v, t)
        v128_t lb2 = wasm_i32x4_sub(tv, tt); // d(v, L) - d(t, L) <= d(v, t)
        best = wasm_i32x4_max(best, wasm_i32x4_max(lb1, lb2));
    }

    int32_t a = wasm_i32x4_extract_lane(best, 0);
    int32_t b = wasm_i32x4_extract_lane(best, 1);
    int32_t c = wasm_i32x4_extract_lane(best, 2);
    int32_t d = wasm_i32x4_extract_lane(best, 3);
    int32_t m0 = (a > b) ? a : b;
    int32_t m1 = (c > d) ? c : d;
    return (m0 > m1) ? m0 : m1;
}

} // namespace

void build_road_network(RoadGraph &g, uint64_t seed) {
    g.n = kNumVerts;
    const int32_t max_edges = kNumVerts * 10;
    RawEdge *raw = static_cast<RawEdge *>(glorp_malloc(static_cast<size_t>(max_edges) * sizeof(RawEdge)));
    int32_t m = 0;
    uint64_t rng = seed;

    auto add_dir_edge = [&](int32_t u, int32_t v, int32_t w) {
        if (m < max_edges) raw[m++] = {u, v, w};
    };

    auto is_bridge_y = [](int y) {
        return y == 8 || y == 25 || y == 41;
    };

    for (int y = 0; y < kGridH; y++) {
        for (int x = 0; x < kGridW; x++) {
            int32_t u = y * kGridW + x;
            bool arterial_x = (y % 5 == 0);
            bool arterial_y = (x % 5 == 0);

            if (x + 1 < kGridW) {
                // River barrier between x=24 and x=25 except at bridges
                if (x != 24 || is_bridge_y(y)) {
                    int32_t v = y * kGridW + (x + 1);
                    rng = glorp_splitmix64(&rng);
                    int32_t base = arterial_x ? 45 : 95;
                    int32_t jit = static_cast<int32_t>(rng % 25ULL);
                    int32_t elev = ((x + y) & 1) ? 7 : -4;
                    add_dir_edge(u, v, base + jit + elev);
                    add_dir_edge(v, u, base + jit - elev);
                }
            }
            if (y + 1 < kGridH) {
                int32_t v = (y + 1) * kGridW + x;
                rng = glorp_splitmix64(&rng);
                int32_t base = arterial_y ? 45 : 95;
                int32_t jit = static_cast<int32_t>(rng % 25ULL);
                int32_t elev = ((x * 3 + y) & 1) ? 6 : -3;
                add_dir_edge(u, v, base + jit + elev);
                add_dir_edge(v, u, base + jit - elev);
            }
            // Diagonal arterial connectors on 5x5 supergrid (excluding river crossings)
            if ((x % 5 == 0) && (y % 5 == 0) && x + 5 < kGridW && y + 5 < kGridH) {
                if (!(x < 25 && x + 5 >= 25)) {
                    int32_t v = (y + 5) * kGridW + (x + 5);
                    rng = glorp_splitmix64(&rng);
                    int32_t w = 260 + static_cast<int32_t>(rng % 40ULL);
                    add_dir_edge(u, v, w);
                    add_dir_edge(v, u, w + 12);
                }
            }
        }
    }

    g.m = m;
    g.fwd_head = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(g.n + 1), sizeof(int32_t)));
    g.rev_head = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(g.n + 1), sizeof(int32_t)));
    g.fwd_edges = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(m) * sizeof(Edge)));
    g.rev_edges = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(m) * sizeof(Edge)));

    for (int32_t i = 0; i < m; i++) {
        g.fwd_head[raw[i].u + 1]++;
        g.rev_head[raw[i].v + 1]++;
    }
    for (int32_t i = 1; i <= g.n; i++) {
        g.fwd_head[i] += g.fwd_head[i - 1];
        g.rev_head[i] += g.rev_head[i - 1];
    }

    int32_t *fpos = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));
    int32_t *rpos = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));
    memcpy(fpos, g.fwd_head, static_cast<size_t>(g.n) * sizeof(int32_t));
    memcpy(rpos, g.rev_head, static_cast<size_t>(g.n) * sizeof(int32_t));

    for (int32_t i = 0; i < m; i++) {
        int32_t u = raw[i].u;
        int32_t v = raw[i].v;
        int32_t w = raw[i].w;
        g.fwd_edges[fpos[u]++] = {v, w};
        g.rev_edges[rpos[v]++] = {u, w};
    }

    glorp_free(rpos);
    glorp_free(fpos);
    glorp_free(raw);
}

void precompute_landmarks(const RoadGraph &g, LandmarkTable &lt, int32_t initial_seed_v) {
    size_t tbl_bytes = static_cast<size_t>(g.n) * kNumLandmarks * sizeof(int32_t);
    uint8_t *raw_from = static_cast<uint8_t *>(glorp_malloc(tbl_bytes + 15u));
    uint8_t *raw_to = static_cast<uint8_t *>(glorp_malloc(tbl_bytes + 15u));
    lt.dist_from_l = reinterpret_cast<int32_t *>((reinterpret_cast<uintptr_t>(raw_from) + 15u) & ~static_cast<uintptr_t>(15u));
    lt.dist_to_l = reinterpret_cast<int32_t *>((reinterpret_cast<uintptr_t>(raw_to) + 15u) & ~static_cast<uintptr_t>(15u));

    int32_t *tmp_from = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));
    int32_t *tmp_to = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));
    int32_t *min_d = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));

    // Seed farthest-first landmark selection from initial_seed_v
    dijkstra_all(g.fwd_head, g.fwd_edges, g.n, initial_seed_v, tmp_from);
    int32_t first_l = 0;
    int32_t best_d = -1;
    for (int32_t v = 0; v < g.n; v++) {
        min_d[v] = kInf;
        if (tmp_from[v] < kInf && tmp_from[v] > best_d) {
            best_d = tmp_from[v];
            first_l = v;
        }
    }

    int32_t cur_l = first_l;
    for (int k = 0; k < kNumLandmarks; k++) {
        lt.landmarks[k] = cur_l;
        dijkstra_all(g.fwd_head, g.fwd_edges, g.n, cur_l, tmp_from);
        dijkstra_all(g.rev_head, g.rev_edges, g.n, cur_l, tmp_to);

        int32_t next_l = 0;
        int32_t next_best = -1;
        for (int32_t v = 0; v < g.n; v++) {
            lt.dist_from_l[static_cast<size_t>(v) * kNumLandmarks + k] = tmp_from[v];
            lt.dist_to_l[static_cast<size_t>(v) * kNumLandmarks + k] = tmp_to[v];
            if (tmp_from[v] < min_d[v]) min_d[v] = tmp_from[v];
            if (min_d[v] < kInf && min_d[v] > next_best) {
                next_best = min_d[v];
                next_l = v;
            }
        }
        cur_l = next_l;
    }

    glorp_free(min_d);
    glorp_free(tmp_to);
    glorp_free(tmp_from);
}

QueryResult run_alt_astar(const RoadGraph &g, const LandmarkTable &lt, int32_t src, int32_t dst) {
    int32_t *gscore = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));
    int32_t *parent = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));
    for (int32_t i = 0; i < g.n; i++) {
        gscore[i] = kInf;
        parent[i] = -1;
    }

    HeapItem *hbuf = static_cast<HeapItem *>(glorp_malloc(static_cast<size_t>(g.n * 8) * sizeof(HeapItem)));
    MinHeap heap;
    heap.init(hbuf, g.n * 8);

    gscore[src] = 0;
    heap.push(simd_alt_h(lt, src, dst), src);

    uint32_t popped = 0;
    int32_t best_dist = kInf;

    while (heap.size > 0) {
        HeapItem cur = heap.pop();
        int32_t u = cur.v;
        int32_t h_u = simd_alt_h(lt, u, dst);
        if (cur.key - h_u > gscore[u]) continue;
        popped++;
        if (u == dst) {
            best_dist = gscore[u];
            break;
        }
        int32_t e0 = g.fwd_head[u];
        int32_t e1 = g.fwd_head[u + 1];
        for (int32_t e = e0; e < e1; e++) {
            int32_t v = g.fwd_edges[e].to;
            int32_t ng = gscore[u] + g.fwd_edges[e].w;
            if (ng < gscore[v]) {
                gscore[v] = ng;
                parent[v] = u;
                int32_t f = ng + simd_alt_h(lt, v, dst);
                heap.push(f, v);
            }
        }
    }

    uint64_t ph = glorp_fnv1a64_init();
    uint32_t plen = 0;
    if (best_dist < kInf) {
        for (int32_t cur = dst; cur != -1; cur = parent[cur]) {
            ph = glorp_fnv1a64_u64(ph, static_cast<uint64_t>(cur));
            plen++;
            if (cur == src) break;
        }
    }

    glorp_free(hbuf);
    glorp_free(parent);
    glorp_free(gscore);
    return {best_dist, popped, plen, ph};
}

QueryResult run_plain_dijkstra(const RoadGraph &g, int32_t src, int32_t dst) {
    int32_t *gscore = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));
    for (int32_t i = 0; i < g.n; i++) gscore[i] = kInf;

    HeapItem *hbuf = static_cast<HeapItem *>(glorp_malloc(static_cast<size_t>(g.n * 8) * sizeof(HeapItem)));
    MinHeap heap;
    heap.init(hbuf, g.n * 8);

    gscore[src] = 0;
    heap.push(0, src);

    uint32_t popped = 0;
    int32_t best_dist = kInf;

    while (heap.size > 0) {
        HeapItem cur = heap.pop();
        if (cur.key != gscore[cur.v]) continue;
        popped++;
        if (cur.v == dst) {
            best_dist = cur.key;
            break;
        }
        int32_t e0 = g.fwd_head[cur.v];
        int32_t e1 = g.fwd_head[cur.v + 1];
        for (int32_t e = e0; e < e1; e++) {
            int32_t v = g.fwd_edges[e].to;
            int32_t ng = cur.key + g.fwd_edges[e].w;
            if (ng < gscore[v]) {
                gscore[v] = ng;
                heap.push(ng, v);
            }
        }
    }

    glorp_free(hbuf);
    glorp_free(gscore);
    return {best_dist, popped, 0, 0};
}

} // namespace alt
