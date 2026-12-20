#include "blossom.hpp"
#include "arena.hpp"

#include <wasm_simd128.h>

namespace {

constexpr uint8_t STATE_UNVISITED = 0;
constexpr uint8_t STATE_EVEN = 1;
constexpr uint8_t STATE_ODD = 2;

// SIMD128-accelerated i32 fill (4 elements per v128 store)
static void simd_fill_i32(int32_t* dst, int32_t n, int32_t val) {
    v128_t v = wasm_i32x4_splat(val);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        wasm_v128_store(dst + i, v);
    }
    for (; i < n; i++) {
        dst[i] = val;
    }
}

// SIMD128-accelerated byte fill (16 bytes per v128 store)
static void simd_fill_u8(uint8_t* dst, int32_t n, uint8_t val) {
    v128_t v = wasm_i8x16_splat(static_cast<int8_t>(val));
    int32_t i = 0;
    for (; i + 16 <= n; i += 16) {
        wasm_v128_store(dst + i, v);
    }
    for (; i < n; i++) {
        dst[i] = val;
    }
}

// SIMD128-accelerated iota initialization: dst[i] = i
static void simd_iota_i32(int32_t* dst, int32_t n) {
    v128_t cur = wasm_i32x4_make(0, 1, 2, 3);
    v128_t step = wasm_i32x4_splat(4);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        wasm_v128_store(dst + i, cur);
        cur = wasm_i32x4_add(cur, step);
    }
    for (; i < n; i++) {
        dst[i] = i;
    }
}

// SIMD128-accelerated blossom base relabeling + newly-EVEN queue promotion.
// Any vertex i whose current base[i] lies in the contracted odd cycle (in_blossom[base[i]] != 0)
// is lifted to the new blossom base `lca`, and if it was previously ODD, promoted to EVEN.
static uint32_t simd_contract_relabel(
    int32_t* base,
    uint8_t* state,
    const uint8_t* in_blossom,
    int32_t* queue,
    int32_t& q_tail,
    int32_t n,
    int32_t lca
) {
    v128_t v_lca = wasm_i32x4_splat(lca);
    v128_t v_zero = wasm_i32x4_splat(0);
    uint32_t nested_hits = 0;
    int32_t i = 0;

    for (; i + 4 <= n; i += 4) {
        int32_t b0 = base[i];
        int32_t b1 = base[i + 1];
        int32_t b2 = base[i + 2];
        int32_t b3 = base[i + 3];

        // Gather 4 in_blossom flags into a v128 mask
        v128_t flags = wasm_i32x4_make(
            static_cast<int32_t>(in_blossom[b0]),
            static_cast<int32_t>(in_blossom[b1]),
            static_cast<int32_t>(in_blossom[b2]),
            static_cast<int32_t>(in_blossom[b3])
        );
        v128_t mask = wasm_i32x4_ne(flags, v_zero);
        int32_t bm = wasm_i32x4_bitmask(mask);
        if (bm == 0) continue;

        v128_t cur_base = wasm_v128_load(base + i);
        v128_t new_base = wasm_v128_bitselect(v_lca, cur_base, mask);
        wasm_v128_store(base + i, new_base);

        // Promote newly-EVEN vertices & count nested sub-blossom absorptions
        for (int32_t lane = 0; lane < 4; lane++) {
            if ((bm & (1 << lane)) != 0) {
                int32_t v = i + lane;
                if (base[v] == lca && v != lca) {
                    int32_t old_b = (lane == 0 ? b0 : lane == 1 ? b1 : lane == 2 ? b2 : b3);
                    if (old_b != v) nested_hits++;
                }
                if (state[v] != STATE_EVEN) {
                    state[v] = STATE_EVEN;
                    queue[q_tail++] = v;
                }
            }
        }
    }

    for (; i < n; i++) {
        int32_t old_b = base[i];
        if (in_blossom[old_b]) {
            if (old_b != i) nested_hits++;
            base[i] = lca;
            if (state[i] != STATE_EVEN) {
                state[i] = STATE_EVEN;
                queue[q_tail++] = i;
            }
        }
    }
    return nested_hits;
}

// SIMD128-accelerated count of matched vertices (match[i] >= 0)
static int32_t simd_count_matched(const int32_t* match, int32_t n) {
    v128_t v_zero = wasm_i32x4_splat(0);
    v128_t acc = wasm_i32x4_splat(0);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t m = wasm_v128_load(match + i);
        v128_t ge0 = wasm_i32x4_ge(m, v_zero); // -1 if matched, 0 if -1
        acc = wasm_i32x4_sub(acc, ge0);        // add +1 per matched lane
    }
    int32_t sum = wasm_i32x4_extract_lane(acc, 0) +
                  wasm_i32x4_extract_lane(acc, 1) +
                  wasm_i32x4_extract_lane(acc, 2) +
                  wasm_i32x4_extract_lane(acc, 3);
    for (; i < n; i++) {
        if (match[i] >= 0) sum++;
    }
    return sum;
}

// SIMD128-accelerated scan for next unmatched vertex (match[i] == -1)
static int32_t simd_find_next_free(const int32_t* match, int32_t start, int32_t n) {
    v128_t v_neg1 = wasm_i32x4_splat(-1);
    int32_t i = start;
    for (; i + 4 <= n; i += 4) {
        v128_t m = wasm_v128_load(match + i);
        int32_t bm = wasm_i32x4_bitmask(wasm_i32x4_eq(m, v_neg1));
        if (bm != 0) {
            return i + __builtin_ctz(static_cast<unsigned>(bm));
        }
    }
    for (; i < n; i++) {
        if (match[i] == -1) return i;
    }
    return -1;
}

} // namespace

void BlossomSolver::karp_sipser_warm_start() {
    // Phase 1: Karp-Sipser degree-1 leaf reduction queue (provably optimal choices)
    int32_t* rem_deg = arena_alloc<int32_t>(static_cast<size_t>(n_));
    int32_t q_head = 0, q_tail = 0;
    for (int32_t v = 0; v < n_; v++) {
        int32_t d = g_->offsets[v + 1] - g_->offsets[v];
        rem_deg[v] = d;
        if (d == 1) queue_[q_tail++] = v;
    }

    auto remove_matched = [&](int32_t x) {
        for (int32_t e = g_->offsets[x]; e < g_->offsets[x + 1]; e++) {
            int32_t nb = g_->adj[e];
            if (match_[nb] == -1) {
                rem_deg[nb]--;
                if (rem_deg[nb] == 1) {
                    queue_[q_tail++] = nb;
                }
            }
        }
    };

    while (q_head < q_tail) {
        int32_t v = queue_[q_head++];
        if (match_[v] != -1) continue;
        for (int32_t e = g_->offsets[v]; e < g_->offsets[v + 1]; e++) {
            int32_t u = g_->adj[e];
            if (match_[u] == -1) {
                match_[v] = u;
                match_[u] = v;
                remove_matched(v);
                remove_matched(u);
                break;
            }
        }
    }

    // Phase 2: Min-degree greedy matching for remaining free vertices
    for (int32_t v = 0; v < n_; v++) {
        if (match_[v] != -1) continue;
        int32_t best_u = -1;
        int32_t best_deg = 0x7fffffff;
        for (int32_t e = g_->offsets[v]; e < g_->offsets[v + 1]; e++) {
            int32_t u = g_->adj[e];
            if (match_[u] == -1 && rem_deg[u] < best_deg) {
                best_deg = rem_deg[u];
                best_u = u;
            }
        }
        if (best_u != -1) {
            match_[v] = best_u;
            match_[best_u] = v;
        }
    }
}

int32_t BlossomSolver::find_lca(int32_t a, int32_t b) {
    cur_stamp_++;
    while (true) {
        a = base_[a];
        lca_stamp_[a] = cur_stamp_;
        lca_steps_++;
        if (match_[a] == -1) break;
        a = parent_[match_[a]];
    }
    while (true) {
        b = base_[b];
        lca_steps_++;
        if (lca_stamp_[b] == cur_stamp_) return b;
        b = parent_[match_[b]];
    }
}

void BlossomSolver::mark_path(int32_t v, int32_t lca, int32_t child) {
    while (base_[v] != lca) {
        in_blossom_[base_[v]] = 1;
        in_blossom_[base_[match_[v]]] = 1;
        parent_[v] = child;
        child = match_[v];
        v = parent_[match_[v]];
    }
}

void BlossomSolver::contract_blossom(int32_t u, int32_t v, int32_t& q_tail) {
    int32_t lca = find_lca(u, v);
    simd_fill_u8(in_blossom_, n_, 0);
    mark_path(u, lca, v);
    mark_path(v, lca, u);

    uint32_t nested = simd_contract_relabel(base_, state_, in_blossom_, queue_, q_tail, n_, lca);
    blossoms_contracted_++;
    if (nested > 0) {
        nested_contractions_ += nested;
    }
}

int32_t BlossomSolver::find_augmenting_path(int32_t root) {
    simd_fill_u8(state_, n_, STATE_UNVISITED);
    simd_fill_i32(parent_, n_, -1);
    simd_iota_i32(base_, n_);

    int32_t q_head = 0, q_tail = 0;
    state_[root] = STATE_EVEN;
    queue_[q_tail++] = root;

    while (q_head < q_tail) {
        int32_t v = queue_[q_head++];
        int32_t e_start = g_->offsets[v];
        int32_t e_end = g_->offsets[v + 1];

        for (int32_t e = e_start; e < e_end; e++) {
            int32_t u = g_->adj[e];
            bfs_edges_scanned_++;

            if (base_[v] == base_[u] || match_[v] == u) {
                continue;
            }

            if (state_[u] == STATE_EVEN) {
                // Odd alternating cycle discovered: shrink into a blossom at LCA(v, u)
                contract_blossom(v, u, q_tail);
            } else if (state_[u] == STATE_UNVISITED) {
                parent_[u] = v;
                if (match_[u] == -1) {
                    // Unmatched vertex reached -> augmenting path found!
                    return u;
                }
                int32_t mu = match_[u];
                state_[u] = STATE_ODD;
                state_[mu] = STATE_EVEN;
                queue_[q_tail++] = mu;
            }
        }
    }
    return -1;
}

void BlossomSolver::augment_path(int32_t endpoint) {
    // Lift and flip augmenting path back to the free root (automatically expanding blossoms)
    int32_t v = endpoint;
    while (v != -1) {
        int32_t pv = parent_[v];
        int32_t next_v = match_[pv];
        match_[v] = pv;
        match_[pv] = v;
        v = next_v;
    }
}

bool BlossomSolver::verify_gallai_edmonds(BlossomResult& res) {
    // 1. Validate matching legality: symmetry, no self-loops, every matched pair is an edge
    int32_t matched_v = simd_count_matched(match_, n_);
    if ((matched_v & 1) != 0) return false;
    res.matching_size = matched_v / 2;

    for (int32_t v = 0; v < n_; v++) {
        int32_t u = match_[v];
        if (u == -1) continue;
        if (u < 0 || u >= n_ || u == v) return false;
        if (match_[u] != v) return false;
        if (v < u && !g_->has_edge(v, u)) return false;
    }

    // 2. Build global multi-source alternating forest from ALL unmatched vertices
    //    with full blossom contraction to obtain the exact Gallai-Edmonds partition (D, A, C)
    simd_fill_u8(state_, n_, STATE_UNVISITED);
    simd_fill_i32(parent_, n_, -1);
    simd_iota_i32(base_, n_);

    int32_t q_head = 0, q_tail = 0;
    for (int32_t v = 0; v < n_; v++) {
        if (match_[v] == -1) {
            state_[v] = STATE_EVEN;
            queue_[q_tail++] = v;
        }
    }

    while (q_head < q_tail) {
        int32_t v = queue_[q_head++];
        for (int32_t e = g_->offsets[v]; e < g_->offsets[v + 1]; e++) {
            int32_t u = g_->adj[e];
            if (base_[v] == base_[u] || match_[v] == u) continue;

            if (state_[u] == STATE_EVEN) {
                // Verify v and u belong to the SAME tree (otherwise an augmenting path exists!)
                int32_t ra = base_[v];
                while (match_[ra] != -1) ra = base_[parent_[match_[ra]]];
                int32_t rb = base_[u];
                while (match_[rb] != -1) rb = base_[parent_[match_[rb]]];
                if (ra != rb) {
                    return false; // Augmenting path missed -> NOT maximum!
                }
                contract_blossom(v, u, q_tail);
            } else if (state_[u] == STATE_UNVISITED) {
                if (match_[u] == -1) {
                    return false; // Free vertex adjacent to EVEN vertex -> NOT maximum!
                }
                parent_[u] = v;
                int32_t mu = match_[u];
                state_[u] = STATE_ODD;
                state_[mu] = STATE_EVEN;
                queue_[q_tail++] = mu;
            }
        }
    }

    // 3. Classify Gallai-Edmonds sets: D = EVEN, A = ODD, C = UNVISITED
    int32_t d_cnt = 0, a_cnt = 0, c_cnt = 0;
    for (int32_t v = 0; v < n_; v++) {
        if (state_[v] == STATE_EVEN) d_cnt++;
        else if (state_[v] == STATE_ODD) a_cnt++;
        else c_cnt++;
    }
    res.ge_d_count = d_cnt;
    res.ge_a_count = a_cnt;
    res.ge_c_count = c_cnt;

    // Structural Gallai-Edmonds invariants:
    //   - No edges between D and C
    //   - Every vertex in A is matched to a vertex in D
    //   - Every vertex in C is matched to a vertex in C
    for (int32_t v = 0; v < n_; v++) {
        if (state_[v] == STATE_ODD) {
            if (match_[v] == -1 || state_[match_[v]] != STATE_EVEN) return false;
        } else if (state_[v] == STATE_UNVISITED) {
            if (match_[v] == -1 || state_[match_[v]] != STATE_UNVISITED) return false;
        } else {
            for (int32_t e = g_->offsets[v]; e < g_->offsets[v + 1]; e++) {
                if (state_[g_->adj[e]] == STATE_UNVISITED) return false;
            }
        }
    }

    // 4. Count odd connected components of G \ A (Tutte-Berge Barrier A)
    uint8_t* vis = arena_calloc<uint8_t>(static_cast<size_t>(n_));
    int32_t odd_comps = 0;
    for (int32_t v = 0; v < n_; v++) {
        if (state_[v] == STATE_ODD || vis[v]) continue;
        int32_t c_head = 0, c_tail = 0;
        vis[v] = 1;
        queue_[c_tail++] = v;
        while (c_head < c_tail) {
            int32_t cur = queue_[c_head++];
            for (int32_t e = g_->offsets[cur]; e < g_->offsets[cur + 1]; e++) {
                int32_t nb = g_->adj[e];
                if (state_[nb] != STATE_ODD && !vis[nb]) {
                    vis[nb] = 1;
                    queue_[c_tail++] = nb;
                }
            }
        }
        if ((c_tail & 1) != 0) {
            odd_comps++;
        }
    }
    res.odd_components = odd_comps;

    // 5. Exact Tutte-Berge Optimality Identity:
    //      2 * |M| == |V| - odd(G \ A) + |A|
    return (2 * res.matching_size) == (n_ - odd_comps + a_cnt);
}

BlossomResult BlossomSolver::solve(const CsrGraph& g, bool use_warm_start) {
    g_ = &g;
    n_ = g.num_vertices;
    match_ = arena_alloc<int32_t>(static_cast<size_t>(n_));
    parent_ = arena_alloc<int32_t>(static_cast<size_t>(n_));
    base_ = arena_alloc<int32_t>(static_cast<size_t>(n_));
    state_ = arena_alloc<uint8_t>(static_cast<size_t>(n_));
    in_blossom_ = arena_alloc<uint8_t>(static_cast<size_t>(n_));
    queue_ = arena_alloc<int32_t>(static_cast<size_t>(n_));
    lca_stamp_ = arena_calloc<int32_t>(static_cast<size_t>(n_));
    cur_stamp_ = 0;

    blossoms_contracted_ = 0;
    nested_contractions_ = 0;
    bfs_edges_scanned_ = 0;
    lca_steps_ = 0;

    simd_fill_i32(match_, n_, -1);

    if (use_warm_start) {
        karp_sipser_warm_start();
    }

    uint64_t augs = 0;
    int32_t v = simd_find_next_free(match_, 0, n_);
    while (v != -1) {
        int32_t endpoint = find_augmenting_path(v);
        if (endpoint != -1) {
            augment_path(endpoint);
            augs++;
        }
        v = simd_find_next_free(match_, v + 1, n_);
    }

    BlossomResult res;
    res.match = match_;
    res.augmentations = augs;
    res.blossoms_contracted = blossoms_contracted_;
    res.nested_contractions = nested_contractions_;
    res.bfs_edges_scanned = bfs_edges_scanned_;
    res.lca_steps = lca_steps_;
    res.certificate_valid = verify_gallai_edmonds(res);
    return res;
}
