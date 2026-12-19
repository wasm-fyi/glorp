#include "node2vec.hpp"
#include "xxhash.h"
#include <wasm_simd128.h>

WalkStats run_node2vec_regime(const CsrGraph *g, const Node2VecParams &params, uint64_t seed) {
    uint32_t N = g->num_nodes;
    uint32_t E = g->num_edges;

    uint32_t max_deg = 1;
    uint64_t total_edge_alias_entries = 0;
    for (uint32_t u = 0; u < N; u++) {
        uint32_t d = g->degree(u);
        if (d > max_deg) max_deg = d;
    }
    for (uint32_t e = 0; e < E; e++) {
        uint32_t v = g->dst[e];
        total_edge_alias_entries += g->degree(v);
    }

    AliasTablePool pool;
    pool.init(E + uint32_t(total_edge_alias_entries));

    auto *node_slices = static_cast<AliasSlice *>(glorp_malloc(N * sizeof(AliasSlice)));
    auto *edge_slices = static_cast<AliasSlice *>(glorp_malloc(E * sizeof(AliasSlice)));

    uint32_t scratch_cap = (max_deg + 4u) & ~3u;
    auto *w_buf = static_cast<float *>(glorp_malloc(scratch_cap * sizeof(float)));
    auto *norm_buf = static_cast<float *>(glorp_malloc(scratch_cap * sizeof(float)));
    auto *small_stk = static_cast<uint32_t *>(glorp_malloc(scratch_cap * sizeof(uint32_t)));
    auto *large_stk = static_cast<uint32_t *>(glorp_malloc(scratch_cap * sizeof(uint32_t)));

    /* 1. Build first-order vertex transition alias tables */
    for (uint32_t u = 0; u < N; u++) {
        uint32_t lo = g->offsets[u];
        uint32_t d = g->offsets[u + 1u] - lo;
        node_slices[u] = build_vose_alias(pool, &g->weights[lo], d, norm_buf, small_stk, large_stk);
    }

    /* 2. Build second-order biased edge transition alias tables using NeighborHashTable + SIMD128 */
    const float inv_p = 1.0f / params.p;
    const float inv_q = 1.0f / params.q;
    for (uint32_t t = 0; t < N; t++) {
        uint32_t t_lo = g->offsets[t];
        uint32_t t_hi = g->offsets[t + 1u];
        for (uint32_t e = t_lo; e < t_hi; e++) {
            uint32_t v = g->dst[e];
            uint32_t v_lo = g->offsets[v];
            uint32_t dv = g->offsets[v + 1u] - v_lo;
            for (uint32_t idx = 0; idx < dv; idx++) {
                uint32_t x = g->dst[v_lo + idx];
                float alpha = (x == t) ? inv_p : (g->edge_lookup.has_edge(t, x) ? 1.0f : inv_q);
                w_buf[idx] = g->weights[v_lo + idx] * alpha;
            }
            edge_slices[e] = build_vose_alias(pool, w_buf, dv, norm_buf, small_stk, large_stk);
        }
    }

    /* Reverse edge lookup index: map (u, v) -> CSR edge index in O(log deg(u)) */
    auto find_csr_edge = [&](uint32_t u, uint32_t v) -> uint32_t {
        uint32_t lo = g->offsets[u];
        uint32_t hi = g->offsets[u + 1u];
        while (lo < hi) {
            uint32_t mid = lo + ((hi - lo) >> 1);
            uint32_t mv = g->dst[mid];
            if (mv == v) return mid;
            if (mv < v) lo = mid + 1u;
            else hi = mid;
        }
        return g->offsets[u];
    };

    /* 3. Generate biased second-order random walks and accumulate SIMD128 skip-gram embeddings */
    const uint32_t dim = (params.emb_dim + 3u) & ~3u;
    auto *emb = static_cast<float *>(glorp_malloc(N * dim * sizeof(float)));
    uint64_t rng = seed;
    for (uint32_t u = 0; u < N; u++) {
        for (uint32_t d = 0; d < dim; d++) {
            int32_t r = int32_t(glorp_splitmix64(&rng) & 255ULL) - 128;
            emb[u * dim + d] = float(r) * (1.0f / 512.0f);
        }
    }

    auto *walk_buf = static_cast<uint32_t *>(glorp_malloc(params.walk_len * sizeof(uint32_t)));
    WalkStats stats{};
    uint64_t walk_hash = 0x4E325645435F574BULL ^ seed;

    for (uint32_t round = 0; round < params.walks_per_node; round++) {
        for (uint32_t start = 0; start < N; start++) {
            walk_buf[0] = start;
            uint32_t actual_len = 1;
            if (params.walk_len > 1 && g->degree(start) > 0) {
                uint32_t step1_idx = sample_alias(pool, node_slices[start], rng);
                walk_buf[1] = g->dst[g->offsets[start] + step1_idx];
                actual_len = 2;
                stats.total_steps++;

                uint32_t prev = start;
                uint32_t cur = walk_buf[1];
                uint32_t prev_edge = find_csr_edge(prev, cur);

                for (uint32_t s = 2; s < params.walk_len; s++) {
                    if (g->degree(cur) == 0) break;
                    uint32_t next_idx = sample_alias(pool, edge_slices[prev_edge], rng);
                    uint32_t nxt = g->dst[g->offsets[cur] + next_idx];
                    walk_buf[actual_len++] = nxt;
                    stats.total_steps++;

                    if (nxt == prev) stats.return_steps++;
                    else if (g->edge_lookup.has_edge(prev, nxt)) stats.stay_close_steps++;
                    else stats.outward_steps++;

                    prev = cur;
                    cur = nxt;
                    prev_edge = g->offsets[prev] + next_idx;
                }
            }

            walk_hash = XXH64(walk_buf, actual_len * sizeof(uint32_t), walk_hash ^ (round * 1315423911ULL + start));

            /* Skip-gram co-occurrence nudging with SIMD128 f32x4 vector ops */
            const v128_t v_lr = wasm_f32x4_splat(0.015f);
            const v128_t v_decay = wasm_f32x4_splat(0.995f);
            for (uint32_t i = 0; i < actual_len; i++) {
                uint32_t center = walk_buf[i];
                uint32_t win_lo = (i > params.window_size) ? (i - params.window_size) : 0;
                uint32_t win_hi = (i + params.window_size < actual_len) ? (i + params.window_size) : (actual_len - 1u);
                float *vc = &emb[center * dim];
                for (uint32_t j = win_lo; j <= win_hi; j++) {
                    if (j == i) continue;
                    uint32_t ctx = walk_buf[j];
                    const float *vx = &emb[ctx * dim];
                    for (uint32_t d = 0; d < dim; d += 4) {
                        v128_t c4 = wasm_v128_load(&vc[d]);
                        v128_t x4 = wasm_v128_load(&vx[d]);
                        v128_t upd = wasm_f32x4_add(wasm_f32x4_mul(c4, v_decay), wasm_f32x4_mul(x4, v_lr));
                        wasm_v128_store(&vc[d], upd);
                    }
                }
            }
        }
    }

    stats.walk_hash = walk_hash;
    stats.embedding_hash = XXH64(emb, N * dim * sizeof(float), walk_hash);

    glorp_free(walk_buf);
    glorp_free(emb);
    glorp_free(large_stk);
    glorp_free(small_stk);
    glorp_free(norm_buf);
    glorp_free(w_buf);
    glorp_free(edge_slices);
    glorp_free(node_slices);
    glorp_free(pool.alias);
    glorp_free(pool.prob);
    return stats;
}
