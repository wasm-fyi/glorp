#include "sssp.hpp"
#include <wasm_simd128.h>
#include "xxhash.h"

CsrGraph build_csr_graph(uint32_t n, uint32_t source, const RawWeightedEdge* edges, uint32_t m) {
    CsrGraph g;
    g.n = n;
    g.m = m;
    g.source = source;
    g.offsets = static_cast<uint32_t*>(glorp_calloc(n + 1, sizeof(uint32_t)));
    g.targets = static_cast<uint32_t*>(glorp_malloc(static_cast<size_t>(m ? m : 1) * sizeof(uint32_t)));
    g.weights = static_cast<uint64_t*>(glorp_malloc(static_cast<size_t>(m ? m : 1) * sizeof(uint64_t)));

    for (uint32_t i = 0; i < m; ++i) {
        g.offsets[edges[i].u + 1]++;
        if (edges[i].w > g.max_weight) g.max_weight = edges[i].w;
    }
    for (uint32_t u = 0; u < n; ++u) {
        g.offsets[u + 1] += g.offsets[u];
    }

    uint32_t* cursor = static_cast<uint32_t*>(glorp_malloc((n + 1) * sizeof(uint32_t)));
    memcpy(cursor, g.offsets, (n + 1) * sizeof(uint32_t));
    for (uint32_t i = 0; i < m; ++i) {
        uint32_t idx = cursor[edges[i].u]++;
        g.targets[idx] = edges[i].v;
        g.weights[idx] = edges[i].w;
    }
    return g;
}

// ============================================================================
// Dial's Circular Bucketed Queue SSSP (O(V + E + D_max) for bounded weights)
// ============================================================================

struct DialEntry {
    uint32_t v;
    uint64_t d;
};

SsspResult solve_dial_sssp(const CsrGraph& g) {
    SsspResult res;
    res.dist = static_cast<uint64_t*>(glorp_malloc(g.n * sizeof(uint64_t)));
    res.parent = static_cast<int32_t*>(glorp_malloc(g.n * sizeof(int32_t)));
    for (uint32_t i = 0; i < g.n; ++i) {
        res.dist[i] = INF_DIST;
        res.parent[i] = -1;
    }

    uint32_t num_buckets = static_cast<uint32_t>(g.max_weight) + 1u;
    if (num_buckets < 2u) num_buckets = 2u;
    PodVec<DialEntry>* buckets = static_cast<PodVec<DialEntry>*>(
        glorp_calloc(num_buckets, sizeof(PodVec<DialEntry>)));

    res.dist[g.source] = 0;
    buckets[0].push_back({g.source, 0});
    uint64_t pending = 1;
    uint64_t cur_d = 0;

    while (pending > 0) {
        uint32_t b = static_cast<uint32_t>(cur_d % num_buckets);
        if (buckets[b].empty()) {
            cur_d++;
            continue;
        }
        DialEntry top = buckets[b].pop_back();
        pending--;
        uint32_t u = top.v;
        if (top.d != res.dist[u]) continue;
        res.pops++;

        uint32_t begin = g.offsets[u];
        uint32_t end = g.offsets[u + 1];
        for (uint32_t e = begin; e < end; ++e) {
            uint32_t v = g.targets[e];
            uint64_t nd = top.d + g.weights[e];
            if (nd < res.dist[v]) {
                res.dist[v] = nd;
                res.parent[v] = static_cast<int32_t>(u);
                res.relaxations++;
                uint32_t nb = static_cast<uint32_t>(nd % num_buckets);
                buckets[nb].push_back({v, nd});
                pending++;
            }
        }
    }
    return res;
}

// ============================================================================
// 64-Bucket XOR-MSB Monotone Radix Heap SSSP (O(E + V log C))
// ============================================================================

struct RadixEntry {
    uint64_t key;
    uint32_t v;
};

struct RadixHeap64 {
    PodVec<RadixEntry> buckets[65];
    uint64_t bucket_min[65];
    uint64_t last_popped = 0;
    uint64_t size = 0;
    uint64_t redistributions = 0;

    RadixHeap64() {
        for (int i = 0; i < 65; ++i) bucket_min[i] = UINT64_MAX;
    }

    static inline uint32_t bucket_of(uint64_t key, uint64_t last) {
        uint64_t diff = key ^ last;
        return diff == 0 ? 0u : static_cast<uint32_t>(64 - __builtin_clzll(diff));
    }

    inline void push(uint64_t key, uint32_t v) {
        uint64_t checked = sssp_guard_monotone_exn(key, last_popped);
        uint32_t b = bucket_of(checked, last_popped);
        buckets[b].push_back({checked, v});
        if (checked < bucket_min[b]) bucket_min[b] = checked;
        size++;
    }

    // Tail-recursive redistribution across a single popped bucket slice
    static void redistribute_tail(RadixHeap64* heap, const RadixEntry* items, uint32_t idx, uint32_t count) {
        if (idx >= count) return;
        const RadixEntry item = items[idx];
        uint32_t nb = bucket_of(item.key, heap->last_popped);
        heap->buckets[nb].push_back(item);
        if (item.key < heap->bucket_min[nb]) heap->bucket_min[nb] = item.key;
        heap->redistributions++;
        __attribute__((musttail)) return redistribute_tail(heap, items, idx + 1, count);
    }

    // Tail-recursive bucket pull until buckets[0] is populated
    void pull_min_bucket(uint32_t b) {
        if (!buckets[0].empty()) return;
        if (b >= 65) return;
        if (buckets[b].empty()) {
            __attribute__((musttail)) return pull_min_bucket(b + 1);
        }
        last_popped = bucket_min[b];
        uint32_t count = buckets[b].sz;
        const RadixEntry* items = buckets[b].data;
        buckets[b].clear();
        bucket_min[b] = UINT64_MAX;
        redistribute_tail(this, items, 0, count);
    }

    inline RadixEntry pop_min() {
        if (buckets[0].empty()) {
            pull_min_bucket(1);
        }
        size--;
        return buckets[0].pop_back();
    }
};

// Tail-recursive path hop counter from vertex v back to source
static uint32_t trace_path_hops_tail(const int32_t* parent, uint32_t v, uint32_t src, uint32_t depth, uint32_t limit) {
    if (v == src || parent[v] < 0 || depth >= limit) return depth;
    __attribute__((musttail)) return trace_path_hops_tail(parent, static_cast<uint32_t>(parent[v]), src, depth + 1, limit);
}

SsspResult solve_radix_heap_sssp(const CsrGraph& g) {
    SsspResult res;
    res.dist = static_cast<uint64_t*>(glorp_malloc(g.n * sizeof(uint64_t)));
    res.parent = static_cast<int32_t*>(glorp_malloc(g.n * sizeof(int32_t)));
    for (uint32_t i = 0; i < g.n; ++i) {
        res.dist[i] = INF_DIST;
        res.parent[i] = -1;
    }

    RadixHeap64 heap;
    res.dist[g.source] = 0;
    heap.push(0, g.source);

    while (heap.size > 0) {
        RadixEntry top = heap.pop_min();
        uint32_t u = top.v;
        if (top.key != res.dist[u]) continue;
        res.pops++;

        uint32_t begin = g.offsets[u];
        uint32_t end = g.offsets[u + 1];
        for (uint32_t e = begin; e < end; ++e) {
            uint32_t v = g.targets[e];
            uint64_t nd = top.key + g.weights[e];
            if (nd < res.dist[v]) {
                res.dist[v] = nd;
                res.parent[v] = static_cast<int32_t>(u);
                res.relaxations++;
                heap.push(nd, v);
            }
        }
    }
    res.redistributions = heap.redistributions;
    return res;
}

uint64_t verify_and_digest_sssp(const CsrGraph& g, const SsspResult& res, uint64_t seed) {
    uint64_t reachable = 0;
    uint64_t total_hops = 0;

    // 1. Exact Bellman-Ford optimality condition on every edge (u -> v)
    for (uint32_t u = 0; u < g.n; ++u) {
        uint64_t du = res.dist[u];
        if (du < INF_DIST) {
            reachable++;
            total_hops += trace_path_hops_tail(res.parent, u, g.source, 0, g.n);
            uint32_t begin = g.offsets[u];
            uint32_t end = g.offsets[u + 1];
            for (uint32_t e = begin; e < end; ++e) {
                uint32_t v = g.targets[e];
                if (du + g.weights[e] < res.dist[v]) {
                    __builtin_trap();
                }
            }
        }
    }

    // 2. Wasm 3.0 relaxed-simd vectorized digest over packed distance low/high lanes
    v128_t acc_i = wasm_i32x4_const(0x12345678, 0x9abcdef0, 0x0fedcba9, 0x87654321);
    v128_t acc_f = wasm_f32x4_const(1.0f, 1.5f, 2.0f, 2.5f);
    const v128_t scale_f = wasm_f32x4_const(0.0009765625f, 0.001953125f, 0.00390625f, 0.0078125f);
    const v128_t inf_v = wasm_i32x4_splat(static_cast<int32_t>(INF_DIST & 0xFFFFFFFFu));

    uint32_t i = 0;
    for (; i + 4 <= g.n; i += 4) {
        v128_t dlo = wasm_i32x4_make(
            static_cast<int32_t>(res.dist[i] & 0xFFFFFFFFu),
            static_cast<int32_t>(res.dist[i + 1] & 0xFFFFFFFFu),
            static_cast<int32_t>(res.dist[i + 2] & 0xFFFFFFFFu),
            static_cast<int32_t>(res.dist[i + 3] & 0xFFFFFFFFu));
        v128_t p4 = wasm_v128_load(&res.parent[i]);
        v128_t mask = wasm_i32x4_ge(p4, wasm_i32x4_const(0, 0, 0, 0));
        v128_t sel = wasm_i32x4_relaxed_laneselect(dlo, inf_v, mask);
        acc_i = wasm_i32x4_add(wasm_i32x4_shl(acc_i, 1), wasm_v128_xor(sel, p4));

        v128_t df = wasm_f32x4_convert_i32x4(wasm_v128_and(sel, wasm_i32x4_splat(0xFFFF)));
        acc_f = wasm_f32x4_relaxed_madd(df, scale_f, acc_f);
    }

    uint64_t simd_mix = static_cast<uint64_t>(static_cast<uint32_t>(wasm_i32x4_extract_lane(acc_i, 0)))
                      | (static_cast<uint64_t>(static_cast<uint32_t>(wasm_i32x4_extract_lane(acc_i, 1))) << 32);
    simd_mix ^= static_cast<uint64_t>(static_cast<uint32_t>(wasm_i32x4_extract_lane(acc_i, 2)))
              | (static_cast<uint64_t>(static_cast<uint32_t>(wasm_i32x4_extract_lane(acc_i, 3))) << 32);

    int32_t f0 = static_cast<int32_t>(wasm_f32x4_extract_lane(acc_f, 0));
    int32_t f1 = static_cast<int32_t>(wasm_f32x4_extract_lane(acc_f, 1));
    simd_mix ^= (static_cast<uint64_t>(static_cast<uint32_t>(f0)) << 16) ^ static_cast<uint64_t>(static_cast<uint32_t>(f1));

    uint64_t dist_hash = XXH64(res.dist, static_cast<size_t>(g.n) * sizeof(uint64_t), seed);
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, dist_hash);
    h = glorp_fnv1a64_u64(h, simd_mix);
    h = glorp_fnv1a64_u64(h, reachable);
    h = glorp_fnv1a64_u64(h, total_hops);
    h = glorp_fnv1a64_u64(h, res.pops);
    h = glorp_fnv1a64_u64(h, res.relaxations);
    return h;
}
