#include "vamana.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

namespace diskann {

bool VamanaIndex::cand_less(const Candidate &a, const Candidate &b) {
    if (a.dist != b.dist) return a.dist < b.dist;
    return a.id < b.id;
}

void VamanaIndex::sort_candidates(Candidate *arr, uint32_t len) {
    // Insertion sort is branch-predictable and optimal for small/nearly-sorted candidate lists
    for (uint32_t i = 1; i < len; i++) {
        Candidate key = arr[i];
        uint32_t j = i;
        while (j > 0 && cand_less(key, arr[j - 1])) {
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = key;
    }
}

void VamanaIndex::init(VectorSlab *vec_slab, uint32_t capacity) {
    slab = vec_slab;
    max_nodes = capacity;
    medoid = 0;
    cur_epoch = 1;

    edges         = static_cast<uint32_t *>(glorp_malloc(static_cast<size_t>(capacity) * MAX_R * sizeof(uint32_t)));
    deg           = static_cast<uint16_t *>(glorp_calloc(capacity, sizeof(uint16_t)));
    deleted       = static_cast<uint8_t *>(glorp_calloc(capacity, sizeof(uint8_t)));
    visited_epoch = static_cast<uint32_t *>(glorp_calloc(capacity, sizeof(uint32_t)));

    beam_buf    = static_cast<Candidate *>(glorp_malloc((L_SEARCH + MAX_R + 8) * sizeof(Candidate)));
    visited_buf = static_cast<Candidate *>(glorp_malloc(MAX_CANDIDATES * sizeof(Candidate)));
    prune_buf   = static_cast<Candidate *>(glorp_malloc((MAX_CANDIDATES + MAX_R + 8) * sizeof(Candidate)));
    perm_buf    = static_cast<uint32_t *>(glorp_malloc(capacity * sizeof(uint32_t)));
}

void VamanaIndex::next_epoch() {
    cur_epoch++;
    if (cur_epoch == 0) {
        memset(visited_epoch, 0, static_cast<size_t>(max_nodes) * sizeof(uint32_t));
        cur_epoch = 1;
    }
}

void VamanaIndex::init_random_graph(uint64_t seed) {
    uint64_t rng = seed;
    uint32_t n = slab->count;

    for (uint32_t i = 0; i < n; i++) {
        uint32_t *adj = edges + static_cast<size_t>(i) * MAX_R;
        uint16_t d = 0;
        uint32_t target_deg = (n - 1 < MAX_R) ? (n - 1) : MAX_R;
        while (d < target_deg) {
            uint32_t nb = static_cast<uint32_t>(glorp_splitmix64(&rng) % n);
            if (nb == i) continue;
            bool dup = false;
            for (uint16_t k = 0; k < d; k++) {
                if (adj[k] == nb) { dup = true; break; }
            }
            if (!dup) {
                adj[d++] = nb;
            }
        }
        deg[i] = d;
    }
}

SearchStats VamanaIndex::greedy_search(
    const float *query,
    uint32_t k,
    uint32_t L,
    Candidate *out_topk,
    uint32_t *out_k,
    Candidate *out_visited,
    uint32_t *out_v,
    uint32_t max_visited
) {
    next_epoch();
    SearchStats stats = {0, 0, 0};

    uint32_t beam_len = 0;
    uint32_t vis_len = 0;

    // Seed beam with medoid
    uint32_t start = medoid;
    visited_epoch[start] = cur_epoch;
    float d0 = l2_sq_relaxed_simd(slab->vec_f32(start), query);
    stats.dist_comps++;

    beam_buf[beam_len++] = {start, d0, 0};

    while (true) {
        // Pick closest unexpanded candidate in sorted beam
        int32_t pick = -1;
        for (uint32_t i = 0; i < beam_len; i++) {
            if (!beam_buf[i].expanded) {
                pick = static_cast<int32_t>(i);
                break;
            }
        }
        if (pick < 0) break;

        beam_buf[pick].expanded = 1;
        uint32_t u = beam_buf[pick].id;
        stats.hops++;

        if (out_visited && vis_len < max_visited) {
            out_visited[vis_len++] = beam_buf[pick];
        }

        const uint32_t *adj = edges + static_cast<size_t>(u) * MAX_R;
        uint16_t d = deg[u];

        for (uint16_t ei = 0; ei < d; ei++) {
            uint32_t v = adj[ei];
            if (visited_epoch[v] == cur_epoch) continue;
            visited_epoch[v] = cur_epoch;

            float dv = l2_sq_relaxed_simd(slab->vec_f32(v), query);
            stats.dist_comps++;

            // Insert into sorted beam if beam not full or strictly better than worst in beam
            Candidate c = {v, dv, 0};
            if (beam_len < L || cand_less(c, beam_buf[beam_len - 1])) {
                uint32_t pos = beam_len;
                if (beam_len < L) {
                    beam_len++;
                } else {
                    pos = L - 1;
                }
                while (pos > 0 && cand_less(c, beam_buf[pos - 1])) {
                    beam_buf[pos] = beam_buf[pos - 1];
                    pos--;
                }
                beam_buf[pos] = c;
            }
        }
    }

    // Filter out soft-deleted nodes when returning top-K results
    uint32_t rk = 0;
    for (uint32_t i = 0; i < beam_len && rk < k; i++) {
        if (!deleted[beam_buf[i].id]) {
            out_topk[rk++] = beam_buf[i];
        }
    }
    if (out_k) *out_k = rk;
    if (out_v) *out_v = vis_len;
    stats.visited_count = vis_len;
    return stats;
}

void VamanaIndex::robust_prune(uint32_t p, Candidate *cand, uint32_t cand_len, float alpha, uint32_t R) {
    // Union candidate pool with current out-neighbors of p, deduplicating via epoch table
    next_epoch();
    visited_epoch[p] = cur_epoch; // exclude self-loops

    uint32_t n_pool = 0;
    const float *vp = slab->vec_f32(p);

    for (uint32_t i = 0; i < cand_len; i++) {
        uint32_t id = cand[i].id;
        if (deleted[id] || visited_epoch[id] == cur_epoch) continue;
        visited_epoch[id] = cur_epoch;
        if (n_pool < MAX_CANDIDATES + MAX_R) {
            prune_buf[n_pool++] = {id, l2_sq_relaxed_simd(vp, slab->vec_f32(id)), 0};
        }
    }

    const uint32_t *old_adj = edges + static_cast<size_t>(p) * MAX_R;
    uint16_t old_d = deg[p];
    for (uint16_t i = 0; i < old_d; i++) {
        uint32_t id = old_adj[i];
        if (deleted[id] || visited_epoch[id] == cur_epoch) continue;
        visited_epoch[id] = cur_epoch;
        if (n_pool < MAX_CANDIDATES + MAX_R) {
            prune_buf[n_pool++] = {id, l2_sq_relaxed_simd(vp, slab->vec_f32(id)), 0};
        }
    }

    sort_candidates(prune_buf, n_pool);

    uint32_t *out_adj = edges + static_cast<size_t>(p) * MAX_R;
    uint16_t new_d = 0;

    // DiskANN alpha-RNG occlusion loop
    for (uint32_t i = 0; i < n_pool && new_d < R; i++) {
        if (prune_buf[i].expanded) continue; // occluded by an already-selected neighbor

        uint32_t p_star = prune_buf[i].id;
        out_adj[new_d++] = p_star;
        if (new_d == R) break;

        const float *v_star = slab->vec_f32(p_star);
        for (uint32_t j = i + 1; j < n_pool; j++) {
            if (prune_buf[j].expanded) continue;
            float d_star_prime = l2_sq_relaxed_simd(v_star, slab->vec_f32(prune_buf[j].id));
            if (alpha * d_star_prime <= prune_buf[j].dist) {
                prune_buf[j].expanded = 1; // mark occluded
            }
        }
    }

    deg[p] = new_d;
}

void VamanaIndex::add_reverse_edge(uint32_t from, uint32_t to, float alpha) {
    if (from == to || deleted[from] || deleted[to]) return;
    uint32_t *adj = edges + static_cast<size_t>(from) * MAX_R;
    uint16_t d = deg[from];

    for (uint16_t i = 0; i < d; i++) {
        if (adj[i] == to) return; // edge already present
    }

    if (d < MAX_R) {
        adj[d] = to;
        deg[from] = static_cast<uint16_t>(d + 1);
    } else {
        // Out-degree would exceed R: run RobustPrune on N_out(from) U {to}
        Candidate single = {to, 0.0f, 0};
        robust_prune(from, &single, 1, alpha, MAX_R);
    }
}

void VamanaIndex::run_build_pass(uint64_t seed, float alpha) {
    uint32_t n = slab->count;
    for (uint32_t i = 0; i < n; i++) perm_buf[i] = i;

    // Fisher-Yates deterministic permutation
    uint64_t rng = seed;
    for (uint32_t i = n - 1; i > 0; i--) {
        uint32_t j = static_cast<uint32_t>(glorp_splitmix64(&rng) % (i + 1));
        uint32_t tmp = perm_buf[i];
        perm_buf[i] = perm_buf[j];
        perm_buf[j] = tmp;
    }

    Candidate dummy_top[2];
    uint32_t dummy_k = 0;

    for (uint32_t idx = 0; idx < n; idx++) {
        uint32_t p = perm_buf[idx];
        if (deleted[p]) continue;

        uint32_t vis_n = 0;
        greedy_search(slab->vec_f32(p), 1, L_BUILD, dummy_top, &dummy_k,
                      visited_buf, &vis_n, MAX_CANDIDATES);

        robust_prune(p, visited_buf, vis_n, alpha, MAX_R);

        // Copy out-neighbors locally before adding reverse edges
        uint32_t local_nb[MAX_R];
        uint16_t local_d = deg[p];
        memcpy(local_nb, edges + static_cast<size_t>(p) * MAX_R, local_d * sizeof(uint32_t));

        for (uint16_t ei = 0; ei < local_d; ei++) {
            add_reverse_edge(local_nb[ei], p, alpha);
        }
    }
}

void VamanaIndex::build_two_pass(uint64_t seed, float alpha1, float alpha2) {
    init_random_graph(seed ^ 0x1111222233334444ULL);
    medoid = slab->compute_medoid(deleted);
    run_build_pass(seed ^ 0xAAAA555512345678ULL, alpha1);
    run_build_pass(seed ^ 0x5555AAAA87654321ULL, alpha2);
}

void VamanaIndex::insert_node(uint32_t p, float alpha) {
    deleted[p] = 0;
    deg[p] = 0;

    Candidate dummy_top[2];
    uint32_t dummy_k = 0;
    uint32_t vis_n = 0;

    greedy_search(slab->vec_f32(p), 1, L_BUILD, dummy_top, &dummy_k,
                  visited_buf, &vis_n, MAX_CANDIDATES);
    robust_prune(p, visited_buf, vis_n, alpha, MAX_R);

    uint32_t local_nb[MAX_R];
    uint16_t local_d = deg[p];
    memcpy(local_nb, edges + static_cast<size_t>(p) * MAX_R, local_d * sizeof(uint32_t));

    for (uint16_t ei = 0; ei < local_d; ei++) {
        add_reverse_edge(local_nb[ei], p, alpha);
    }
}

uint32_t VamanaIndex::consolidate_deletes(const uint32_t *del_ids, uint32_t num_del, float alpha) {
    for (uint32_t i = 0; i < num_del; i++) {
        deleted[del_ids[i]] = 1;
    }

    // Recompute medoid if current medoid was deleted
    if (deleted[medoid]) {
        medoid = slab->compute_medoid(deleted);
    }

    uint32_t repaired = 0;
    uint32_t n = slab->count;

    // For every active node whose adjacency touches a deleted node, expand 2-hop
    // surviving neighbors of the deleted node and re-prune with RobustPrune.
    for (uint32_t u = 0; u < n; u++) {
        if (deleted[u]) continue;
        uint32_t *adj = edges + static_cast<size_t>(u) * MAX_R;
        uint16_t d = deg[u];

        bool touches_deleted = false;
        for (uint16_t i = 0; i < d; i++) {
            if (deleted[adj[i]]) {
                touches_deleted = true;
                break;
            }
        }
        if (!touches_deleted) continue;

        uint32_t c_len = 0;
        for (uint16_t i = 0; i < d; i++) {
            uint32_t nb = adj[i];
            if (!deleted[nb]) {
                if (c_len < MAX_CANDIDATES) visited_buf[c_len++] = {nb, 0.0f, 0};
            } else {
                const uint32_t *hop2 = edges + static_cast<size_t>(nb) * MAX_R;
                uint16_t d2 = deg[nb];
                for (uint16_t j = 0; j < d2; j++) {
                    if (!deleted[hop2[j]] && hop2[j] != u && c_len < MAX_CANDIDATES) {
                        visited_buf[c_len++] = {hop2[j], 0.0f, 0};
                    }
                }
            }
        }
        deg[u] = 0; // clear stale deleted entries before robust_prune
        robust_prune(u, visited_buf, c_len, alpha, MAX_R);
        repaired++;
    }

    for (uint32_t i = 0; i < num_del; i++) {
        deg[del_ids[i]] = 0;
    }
    return repaired;
}

void VamanaIndex::exact_knn(const float *query, uint32_t k, Candidate *out_topk) const {
    uint32_t len = 0;
    uint32_t n = slab->count;

    for (uint32_t i = 0; i < n; i++) {
        if (deleted[i]) continue;
        float dist = l2_sq_relaxed_simd(slab->vec_f32(i), query);
        Candidate c = {i, dist, 0};
        if (len < k || cand_less(c, out_topk[len - 1])) {
            uint32_t pos = len;
            if (len < k) {
                len++;
            } else {
                pos = k - 1;
            }
            while (pos > 0 && cand_less(c, out_topk[pos - 1])) {
                out_topk[pos] = out_topk[pos - 1];
                pos--;
            }
            out_topk[pos] = c;
        }
    }
}

RecallReport VamanaIndex::evaluate_queries(uint32_t num_queries, uint64_t seed) {
    RecallReport rep = {num_queries, 0, 0, 0, 0};
    uint64_t rng = seed;

    alignas(16) float q_f32[VEC_DIM];
    alignas(16) int8_t q_i8[VEC_DIM];
    alignas(16) int8_t q_i7[VEC_DIM];

    Candidate approx_k[TOP_K];
    Candidate exact_k[TOP_K];

    for (uint32_t q = 0; q < num_queries; q++) {
        // Generate query near a random active vector to test realistic multi-cluster ANN recall
        uint32_t base_id = static_cast<uint32_t>(glorp_splitmix64(&rng) % slab->count);
        while (deleted[base_id]) {
            base_id = (base_id + 1) % slab->count;
        }
        const float *base = slab->vec_f32(base_id);
        for (uint32_t d = 0; d < VEC_DIM; d++) {
            int32_t b = static_cast<int32_t>(base[d] * 2.0f);
            int32_t jitter = static_cast<int32_t>(glorp_splitmix64(&rng) % 5u) - 2;
            int32_t v = b + jitter;
            if (v < -16) v = -16;
            if (v > 15) v = 15;
            q_f32[d] = (v == 0) ? 0.0f : (static_cast<float>(v) * 0.5f);
        }
        quantize_dyadic_vec(q_f32, q_i8, q_i7);

        uint32_t got_k = 0;
        SearchStats st = greedy_search(q_f32, TOP_K, L_SEARCH, approx_k, &got_k, nullptr, nullptr, 0);
        rep.total_hops += st.hops;
        rep.total_dist_comps += st.dist_comps;

        exact_knn(q_f32, TOP_K, exact_k);

        // Count Recall@K hits (exact distance threshold to handle tie distances fairly)
        float kth_exact_dist = exact_k[TOP_K - 1].dist;
        for (uint32_t i = 0; i < got_k; i++) {
            if (approx_k[i].dist <= kth_exact_dist) {
                rep.hits_at_k++;
            }
            // SQ8 asymmetric relaxed-SIMD inner product rerank + relaxed_laneselect clamping
            int32_t sq8_dot = dot_sq8_relaxed_simd(slab->vec_sq8(approx_k[i].id), q_i7);
            v128_t vd = wasm_i32x4_splat(sq8_dot);
            v128_t vlo = wasm_i32x4_splat(-65536);
            v128_t mask = wasm_i32x4_gt(vd, vlo);
            v128_t clamped = wasm_i32x4_relaxed_laneselect(vd, vlo, mask);
            rep.sq8_score_acc += wasm_i32x4_extract_lane(clamped, 0);
        }
    }

    return rep;
}

uint64_t VamanaIndex::hash_and_validate_graph() const {
    uint64_t h = 0xD15AAA0056A40001ULL;
    uint32_t n = slab->count;

    for (uint32_t u = 0; u < n; u++) {
        uint16_t d = deg[u];
        if (d > MAX_R) __builtin_trap();
        if (deleted[u]) {
            if (d != 0) __builtin_trap();
            continue;
        }
        const uint32_t *adj = edges + static_cast<size_t>(u) * MAX_R;
        for (uint16_t i = 0; i < d; i++) {
            uint32_t v = adj[i];
            if (v == u || v >= n || deleted[v]) __builtin_trap();
            for (uint16_t j = i + 1; j < d; j++) {
                if (adj[j] == v) __builtin_trap();
            }
        }
        h = XXH64(adj, static_cast<size_t>(d) * sizeof(uint32_t), h ^ u);
    }
    return h;
}

} // namespace diskann
