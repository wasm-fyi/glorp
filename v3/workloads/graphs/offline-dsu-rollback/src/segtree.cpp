#include "dsu.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

void TimeSegTree::init(int32_t n_verts, int32_t n_time, int32_t max_intervals) {
    n_verts_ = n_verts;
    n_time_ = n_time;
    dsu_.init(n_verts, max_intervals + 16);

    int32_t seg_nodes = 4 * n_time + 4;
    head_ = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(seg_nodes)));
    for (int32_t i = 0; i < seg_nodes; ++i) head_[i] = -1;

    // Each interval spans at most ~2 * log2(n_time) segment tree nodes
    pool_cap_ = max_intervals * 28 + 64;
    pool_cnt_ = 0;
    next_ = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(pool_cap_)));
    edge_u_ = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(pool_cap_)));
    edge_v_ = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(pool_cap_)));
}

void TimeSegTree::push_node(int32_t node, int32_t nl, int32_t nr, int32_t ql, int32_t qr, int32_t u, int32_t v) {
    if (ql <= nl && nr <= qr) {
        int32_t idx = pool_cnt_++;
        edge_u_[idx] = u;
        edge_v_[idx] = v;
        next_[idx] = head_[node];
        head_[node] = idx;
        return;
    }
    int32_t mid = nl + ((nr - nl) >> 1);
    if (ql <= mid && qr > mid) {
        push_node(node << 1, nl, mid, ql, qr, u, v);
        __attribute__((musttail)) return push_node((node << 1) | 1, mid + 1, nr, ql, qr, u, v);
    } else if (ql <= mid) {
        __attribute__((musttail)) return push_node(node << 1, nl, mid, ql, qr, u, v);
    } else {
        __attribute__((musttail)) return push_node((node << 1) | 1, mid + 1, nr, ql, qr, u, v);
    }
}

void TimeSegTree::add_interval(int32_t l, int32_t r, int32_t u, int32_t v) {
    if (l > r || l >= n_time_ || r < 0) return;
    if (l < 0) l = 0;
    if (r >= n_time_) r = n_time_ - 1;
    push_node(1, 0, n_time_ - 1, l, r, u, v);
}

void TimeSegTree::solve(const TimeQuery *queries, int32_t n_queries, QueryAnswer *out_answers) {
    queries_ = queries;
    q_head_ = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(n_time_)));
    q_next_ = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(n_queries)));
    for (int32_t t = 0; t < n_time_; ++t) q_head_[t] = -1;
    for (int32_t i = 0; i < n_queries; ++i) {
        int32_t t = queries[i].t;
        q_next_[i] = q_head_[t];
        q_head_[t] = i;
    }
    dfs(1, 0, n_time_ - 1, out_answers);
}

void TimeSegTree::dfs(int32_t node, int32_t nl, int32_t nr, QueryAnswer *out_answers) {
    int32_t snap = dsu_.snapshot();
    for (int32_t e = head_[node]; e != -1; e = next_[e]) {
        dsu_.unite(edge_u_[e], edge_v_[e]);
    }
    if (nl == nr) {
        for (int32_t qi = q_head_[nl]; qi != -1; qi = q_next_[qi]) {
            const TimeQuery &q = queries_[qi];
            int32_t ru = dsu_.find_root(q.u);
            int32_t rv = dsu_.find_root(q.v);
            out_answers[q.qid] = {
                static_cast<uint32_t>(ru == rv ? 1 : 0),
                static_cast<uint32_t>(dsu_.comp_count()),
                static_cast<uint32_t>(dsu_.comp_size(ru)),
                static_cast<uint32_t>(dsu_.comp_size(rv)),
            };
        }
    } else {
        int32_t mid = nl + ((nr - nl) >> 1);
        dfs(node << 1, nl, mid, out_answers);
        dfs((node << 1) | 1, mid + 1, nr, out_answers);
    }
    dsu_.rollback(snap);
}

uint64_t simd_hash_answers(const QueryAnswer *ans, int32_t count) {
    v128_t acc_i = wasm_i32x4_const(0x243f6a88, 0x85a308d3, 0x13198a2e, 0x03707344);
    v128_t acc_f = wasm_f32x4_const(1.0f, 1.5f, 2.25f, 3.5f);
    const v128_t scale = wasm_f32x4_const(0.015625f, 0.0078125f, 0.03125f, 0.0625f);
    const v128_t mask = wasm_i32x4_splat(1);

    for (int32_t i = 0; i < count; ++i) {
        v128_t v = wasm_v128_load(&ans[i]);
        v128_t bit = wasm_i32x4_eq(wasm_v128_and(v, mask), mask);
        v128_t alt = wasm_i32x4_shl(v, 3);
        acc_i = wasm_i32x4_add(acc_i, wasm_i32x4_relaxed_laneselect(alt, v, bit));
        v128_t fv = wasm_f32x4_convert_i32x4(v);
        acc_f = wasm_f32x4_relaxed_madd(fv, scale, acc_f);
    }
    uint32_t lanes[4];
    wasm_v128_store(lanes, acc_i);
    float flanes[4];
    wasm_v128_store(flanes, acc_f);
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_bytes(h, lanes, sizeof(lanes));
    h = glorp_fnv1a64_bytes(h, flanes, sizeof(flanes));
    return h;
}
