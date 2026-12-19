#include "euler.hpp"
#include <wasm_simd128.h>
#include "xxhash.h"

struct AdjSlot {
    uint32_t to;
    uint32_t eid;
};

// Tail-recursive verification that a tour edge sequence walks valid endpoints and sums weights
static uint64_t verify_tour_tail(
    const MultiGraph& g,
    const uint32_t* tour_v,
    const uint32_t* tour_e,
    uint32_t idx,
    uint32_t m,
    uint64_t acc_w
) {
    if (idx >= m) return acc_w;
    uint32_t eid = tour_e[idx];
    uint32_t u = tour_v[idx];
    uint32_t v = tour_v[idx + 1];
    const WeightedEdge& e = g.edges[eid];
    if (!((e.u == u && e.v == v) || (e.u == v && e.v == u))) {
        __builtin_trap();
    }
    __attribute__((musttail)) return verify_tour_tail(g, tour_v, tour_e, idx + 1, m, acc_w + e.w);
}

static void dijkstra_from_odd(
    const MultiGraph& g,
    const uint32_t* offsets,
    const AdjSlot* adj,
    uint32_t src,
    uint64_t* dist,
    int32_t* parent_v,
    int32_t* parent_e
) {
    uint32_t n = g.n;
    for (uint32_t i = 0; i < n; ++i) {
        dist[i] = 0x3FFFFFFFFFFFFFFFULL;
        parent_v[i] = -1;
        parent_e[i] = -1;
    }

    // Simple binary min-heap for sparse Dijkstra
    struct HeapNode { uint64_t d; uint32_t v; };
    Vec<HeapNode> heap;
    dist[src] = 0;
    heap.push_back({0, src});

    while (!heap.empty()) {
        HeapNode top = heap[0];
        heap[0] = heap[heap.sz - 1];
        heap.sz--;
        uint32_t cur = 0;
        while (true) {
            uint32_t l = 2 * cur + 1;
            uint32_t r = 2 * cur + 2;
            uint32_t best = cur;
            if (l < heap.sz && heap[l].d < heap[best].d) best = l;
            if (r < heap.sz && heap[r].d < heap[best].d) best = r;
            if (best == cur) break;
            HeapNode tmp = heap[cur];
            heap[cur] = heap[best];
            heap[best] = tmp;
            cur = best;
        }

        if (top.d != dist[top.v]) continue;
        uint32_t begin = offsets[top.v];
        uint32_t end = offsets[top.v + 1];
        for (uint32_t a = begin; a < end; ++a) {
            uint32_t v = adj[a].to;
            uint32_t eid = adj[a].eid;
            uint64_t nd = top.d + g.edges[eid].w;
            if (nd < dist[v]) {
                dist[v] = nd;
                parent_v[v] = static_cast<int32_t>(top.v);
                parent_e[v] = static_cast<int32_t>(eid);
                uint32_t idx = heap.sz;
                heap.push_back({nd, v});
                while (idx > 0) {
                    uint32_t p = (idx - 1) >> 1;
                    if (heap[idx].d < heap[p].d) {
                        HeapNode tmp = heap[idx];
                        heap[idx] = heap[p];
                        heap[p] = tmp;
                        idx = p;
                    } else {
                        break;
                    }
                }
            }
        }
    }
}

static uint64_t simd_digest_tour(const uint32_t* tour_v, uint32_t len, const uint32_t* deg, uint32_t n, uint64_t seed) {
    v128_t acc_i = wasm_i32x4_const(0x13579bdf, 0x2468ace0, 0xdeadbeef, 0xcafebabe);
    v128_t acc_f = wasm_f32x4_const(1.0f, 1.0f, 1.0f, 1.0f);
    const v128_t ones = wasm_i32x4_splat(1);
    const v128_t zeros = wasm_i32x4_splat(0);
    const v128_t scale = wasm_f32x4_const(0.00390625f, 0.0078125f, 0.015625f, 0.03125f);

    for (uint32_t i = 0; i + 4 <= n; i += 4) {
        v128_t vd = wasm_v128_load(&deg[i]);
        v128_t odd_mask = wasm_i32x4_eq(wasm_v128_and(vd, ones), ones);
        v128_t parity = wasm_i32x4_relaxed_laneselect(ones, zeros, odd_mask);
        acc_i = wasm_i32x4_add(wasm_i32x4_shl(acc_i, 1), wasm_v128_xor(vd, parity));
    }

    for (uint32_t i = 0; i + 4 <= len; i += 4) {
        v128_t vt = wasm_v128_load(&tour_v[i]);
        acc_f = wasm_f32x4_relaxed_madd(wasm_f32x4_convert_i32x4(vt), scale, acc_f);
    }

    uint64_t xxh = XXH64(tour_v, static_cast<size_t>(len) * sizeof(uint32_t), seed);
    uint64_t mix = static_cast<uint64_t>(static_cast<uint32_t>(wasm_i32x4_extract_lane(acc_i, 0)))
                 | (static_cast<uint64_t>(static_cast<uint32_t>(wasm_i32x4_extract_lane(acc_i, 1))) << 32);
    mix ^= static_cast<uint64_t>(static_cast<uint32_t>(wasm_f32x4_extract_lane(acc_f, 0)))
         ^ (static_cast<uint64_t>(static_cast<uint32_t>(wasm_f32x4_extract_lane(acc_f, 3))) << 32);
    return xxh ^ mix;
}

EulerTourResult solve_hierholzer_and_cpp(MultiGraph& g, uint32_t start, uint64_t seed) {
    EulerTourResult res;
    uint32_t n = g.n;
    uint64_t orig_w = 0;
    for (uint32_t i = 0; i < g.edges.sz; ++i) {
        orig_w += g.edges[i].w;
    }
    res.original_weight = orig_w;

    Vec<uint32_t> odd_verts;
    for (uint32_t v = 0; v < n; ++v) {
        if (g.deg[v] & 1u) odd_verts.push_back(v);
    }
    res.odd_count = odd_verts.sz;

    // Exercise Wasm 3.0 try_table exception handling when non-Eulerian odd vertices exist
    int32_t need_cpp = euler_check_parity_exn(static_cast<int32_t>(odd_verts.sz), static_cast<int32_t>(g.edges.sz));
    if (need_cpp) {
        uint32_t k = odd_verts.sz;
        if ((k & 1u) != 0u || k > 14u) __builtin_trap();

        // Build CSR adjacency for shortest-path pairing among odd vertices
        uint32_t* offsets = static_cast<uint32_t*>(glorp_calloc(n + 1, sizeof(uint32_t)));
        for (uint32_t i = 0; i < g.edges.sz; ++i) {
            offsets[g.edges[i].u + 1]++;
            offsets[g.edges[i].v + 1]++;
        }
        for (uint32_t u = 0; u < n; ++u) offsets[u + 1] += offsets[u];

        AdjSlot* adj = static_cast<AdjSlot*>(glorp_malloc(static_cast<size_t>(2u * g.edges.sz) * sizeof(AdjSlot)));
        uint32_t* cur = static_cast<uint32_t*>(glorp_malloc((n + 1) * sizeof(uint32_t)));
        memcpy(cur, offsets, (n + 1) * sizeof(uint32_t));
        for (uint32_t i = 0; i < g.edges.sz; ++i) {
            uint32_t u = g.edges[i].u;
            uint32_t v = g.edges[i].v;
            adj[cur[u]++] = {v, i};
            adj[cur[v]++] = {u, i};
        }

        // All-pairs shortest paths among the k odd vertices
        uint64_t* pair_dist = static_cast<uint64_t*>(glorp_malloc(static_cast<size_t>(k * k) * sizeof(uint64_t)));
        int32_t* all_pv = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(k * n) * sizeof(int32_t)));
        int32_t* all_pe = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(k * n) * sizeof(int32_t)));
        uint64_t* tmp_d = static_cast<uint64_t*>(glorp_malloc(n * sizeof(uint64_t)));

        for (uint32_t i = 0; i < k; ++i) {
            int32_t* pv = all_pv + i * n;
            int32_t* pe = all_pe + i * n;
            dijkstra_from_odd(g, offsets, adj, odd_verts[i], tmp_d, pv, pe);
            for (uint32_t j = 0; j < k; ++j) {
                pair_dist[i * k + j] = tmp_d[odd_verts[j]];
            }
        }

        // Exact bitmask DP for Minimum-Weight Perfect Matching on k odd vertices
        uint32_t full = (1u << k) - 1u;
        uint64_t* dp = static_cast<uint64_t*>(glorp_malloc((full + 1u) * sizeof(uint64_t)));
        uint32_t* choice = static_cast<uint32_t*>(glorp_calloc(full + 1u, sizeof(uint32_t)));
        for (uint32_t m = 0; m <= full; ++m) dp[m] = 0x3FFFFFFFFFFFFFFFULL;
        dp[0] = 0;

        for (uint32_t mask = 1u; mask <= full; ++mask) {
            if (__builtin_popcount(mask) & 1) continue;
            uint32_t first = static_cast<uint32_t>(__builtin_ctz(mask));
            uint32_t rest = mask ^ (1u << first);
            for (uint32_t sub = rest; sub; sub &= (sub - 1u)) {
                uint32_t second = static_cast<uint32_t>(__builtin_ctz(sub));
                uint32_t next_mask = rest ^ (1u << second);
                uint64_t cand = dp[next_mask] + pair_dist[first * k + second];
                if (cand < dp[mask]) {
                    dp[mask] = cand;
                    choice[mask] = (first << 8) | second;
                }
            }
        }
        res.added_weight = dp[full];

        // Duplicate shortest-path edges for each matched pair
        uint32_t mask = full;
        while (mask) {
            uint32_t ch = choice[mask];
            uint32_t i = ch >> 8;
            uint32_t j = ch & 0xFFu;
            mask ^= (1u << i) | (1u << j);

            int32_t* pv = all_pv + i * n;
            int32_t* pe = all_pe + i * n;
            uint32_t v = odd_verts[j];
            while (v != odd_verts[i]) {
                int32_t eid = pe[v];
                if (eid < 0) __builtin_trap();
                g.add_edge(g.edges[static_cast<uint32_t>(eid)].u,
                           g.edges[static_cast<uint32_t>(eid)].v,
                           g.edges[static_cast<uint32_t>(eid)].w);
                v = static_cast<uint32_t>(pv[v]);
            }
        }
    }

    // Verify all vertices now have even degree
    for (uint32_t v = 0; v < n; ++v) {
        if (g.deg[v] & 1u) __builtin_trap();
    }

    uint32_t m = g.edges.sz;
    res.edge_count = m;

    // Build CSR adjacency with current-arc pointers for O(E) Hierholzer
    uint32_t* offsets = static_cast<uint32_t*>(glorp_calloc(n + 1, sizeof(uint32_t)));
    for (uint32_t i = 0; i < m; ++i) {
        offsets[g.edges[i].u + 1]++;
        offsets[g.edges[i].v + 1]++;
    }
    for (uint32_t u = 0; u < n; ++u) offsets[u + 1] += offsets[u];

    AdjSlot* adj = static_cast<AdjSlot*>(glorp_malloc(static_cast<size_t>(2u * m) * sizeof(AdjSlot)));
    uint32_t* cur_arc = static_cast<uint32_t*>(glorp_malloc((n + 1) * sizeof(uint32_t)));
    memcpy(cur_arc, offsets, (n + 1) * sizeof(uint32_t));
    for (uint32_t i = 0; i < m; ++i) {
        uint32_t u = g.edges[i].u;
        uint32_t v = g.edges[i].v;
        adj[cur_arc[u]++] = {v, i};
        adj[cur_arc[v]++] = {u, i};
    }
    memcpy(cur_arc, offsets, (n + 1) * sizeof(uint32_t));

    uint8_t* used = static_cast<uint8_t*>(glorp_calloc(m, 1));
    Vec<uint32_t> stk_v;
    Vec<int32_t> stk_e;
    Vec<uint32_t> tour_v;
    Vec<uint32_t> tour_e;
    stk_v.reserve(m + 2);
    stk_e.reserve(m + 2);
    tour_v.reserve(m + 2);
    tour_e.reserve(m + 2);

    stk_v.push_back(start);
    stk_e.push_back(-1);

    while (!stk_v.empty()) {
        uint32_t u = stk_v[stk_v.sz - 1];
        uint32_t end = offsets[u + 1];
        while (cur_arc[u] < end && used[adj[cur_arc[u]].eid]) {
            cur_arc[u]++;
        }
        if (cur_arc[u] < end) {
            AdjSlot s = adj[cur_arc[u]++];
            used[s.eid] = 1;
            stk_v.push_back(s.to);
            stk_e.push_back(static_cast<int32_t>(s.eid));
        } else {
            tour_v.push_back(stk_v.pop_back());
            int32_t pe = stk_e.pop_back();
            if (pe >= 0) tour_e.push_back(static_cast<uint32_t>(pe));
        }
    }

    if (tour_v.sz != m + 1 || tour_e.sz != m || tour_v[0] != tour_v[m]) {
        __builtin_trap();
    }
    for (uint32_t i = 0; i < m; ++i) {
        if (!used[i]) __builtin_trap();
    }

    res.tour_weight = verify_tour_tail(g, tour_v.data, tour_e.data, 0, m, 0);
    if (res.tour_weight != res.original_weight + res.added_weight) {
        __builtin_trap();
    }
    res.digest = simd_digest_tour(tour_v.data, tour_v.sz, g.deg.data, n, seed);
    return res;
}

EulerTourResult solve_directed_hierholzer(
    uint32_t n, const WeightedEdge* edges, uint32_t m, uint32_t start, uint64_t seed
) {
    EulerTourResult res;
    res.edge_count = m;
    uint32_t* in_deg = static_cast<uint32_t*>(glorp_calloc(n, sizeof(uint32_t)));
    uint32_t* out_deg = static_cast<uint32_t*>(glorp_calloc(n, sizeof(uint32_t)));
    uint64_t total_w = 0;

    for (uint32_t i = 0; i < m; ++i) {
        out_deg[edges[i].u]++;
        in_deg[edges[i].v]++;
        total_w += edges[i].w;
    }
    for (uint32_t v = 0; v < n; ++v) {
        if (in_deg[v] != out_deg[v]) __builtin_trap();
    }
    res.original_weight = total_w;
    res.tour_weight = total_w;

    uint32_t* offsets = static_cast<uint32_t*>(glorp_calloc(n + 1, sizeof(uint32_t)));
    for (uint32_t i = 0; i < n; ++i) offsets[i + 1] = offsets[i] + out_deg[i];
    AdjSlot* adj = static_cast<AdjSlot*>(glorp_malloc(m * sizeof(AdjSlot)));
    uint32_t* cur_arc = static_cast<uint32_t*>(glorp_malloc((n + 1) * sizeof(uint32_t)));
    memcpy(cur_arc, offsets, (n + 1) * sizeof(uint32_t));
    for (uint32_t i = 0; i < m; ++i) {
        adj[cur_arc[edges[i].u]++] = {edges[i].v, i};
    }
    memcpy(cur_arc, offsets, (n + 1) * sizeof(uint32_t));

    Vec<uint32_t> stk_v;
    Vec<uint32_t> rev_tour;
    stk_v.reserve(m + 2);
    rev_tour.reserve(m + 2);
    stk_v.push_back(start);

    while (!stk_v.empty()) {
        uint32_t u = stk_v[stk_v.sz - 1];
        if (cur_arc[u] < offsets[u + 1]) {
            AdjSlot s = adj[cur_arc[u]++];
            stk_v.push_back(s.to);
        } else {
            rev_tour.push_back(stk_v.pop_back());
        }
    }

    if (rev_tour.sz != m + 1 || rev_tour[0] != rev_tour[m]) __builtin_trap();
    // Reverse in-place
    for (uint32_t i = 0; i < rev_tour.sz / 2; ++i) {
        uint32_t tmp = rev_tour[i];
        rev_tour[i] = rev_tour[rev_tour.sz - 1 - i];
        rev_tour[rev_tour.sz - 1 - i] = tmp;
    }

    res.digest = simd_digest_tour(rev_tour.data, rev_tour.sz, out_deg, n, seed);
    return res;
}
