#include "candidate_graph.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <math.h>

namespace tsp {

static inline int32_t round_euc2d(float d) {
    return static_cast<int32_t>(d + 0.5f);
}

static void compute_distances_simd(TSPInstance &inst) {
    const int32_t n = inst.n;
    inst.dist = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n) * n * sizeof(int32_t)));
    inst.pi = static_cast<int32_t *>(glorp_calloc(static_cast<size_t>(n), sizeof(int32_t)));

    for (int32_t i = 0; i < n; ++i) {
        const v128_t xi = wasm_f32x4_splat(inst.x[i]);
        const v128_t yi = wasm_f32x4_splat(inst.y[i]);
        int32_t *row = &inst.dist[i * n];
        row[i] = 0;

        int32_t j = 0;
        for (; j + 4 <= n; j += 4) {
            v128_t xj = wasm_v128_load(&inst.x[j]);
            v128_t yj = wasm_v128_load(&inst.y[j]);
            v128_t dx = wasm_f32x4_sub(xi, xj);
            v128_t dy = wasm_f32x4_sub(yi, yj);
            v128_t sq = wasm_f32x4_add(wasm_f32x4_mul(dx, dx), wasm_f32x4_mul(dy, dy));
            v128_t d = wasm_f32x4_sqrt(sq);
            v128_t rounded = wasm_f32x4_add(d, wasm_f32x4_splat(0.5f));
            v128_t ints = wasm_i32x4_trunc_sat_f32x4(rounded);
            wasm_v128_store(&row[j], ints);
        }
        for (; j < n; ++j) {
            float dx = inst.x[i] - inst.x[j];
            float dy = inst.y[i] - inst.y[j];
            row[j] = round_euc2d(sqrtf(dx * dx + dy * dy));
        }
        row[i] = 0;
    }
}

/// Computes a 1-tree (spanning tree on 1..n-1 + two lightest edges from 0) under potentials `pi`.
/// Returns 1-tree cost (scaled by 1) and populates `parent[1..n-1]` and `deg[0..n-1]`.
static int64_t compute_one_tree(const TSPInstance &inst, const int32_t *pi,
                                int32_t *parent, int32_t *deg,
                                int32_t &root_e1, int32_t &root_e2) {
    const int32_t n = inst.n;
    int32_t key[512];
    uint8_t in_mst[512];

    for (int32_t i = 0; i < n; ++i) {
        deg[i] = 0;
        in_mst[i] = 0;
        parent[i] = -1;
        key[i] = 0x3FFFFFFF;
    }

    // Prim's MST on vertices 1 .. n-1
    in_mst[0] = 1; // exclude vertex 0 from MST
    key[1] = 0;
    int64_t tree_cost = 0;

    for (int32_t iter = 1; iter < n; ++iter) {
        int32_t u = -1;
        int32_t best = 0x3FFFFFFF;
        for (int32_t v = 1; v < n; ++v) {
            if (!in_mst[v] && key[v] < best) {
                best = key[v];
                u = v;
            }
        }
        if (u < 0) break;
        in_mst[u] = 1;
        if (parent[u] >= 0) {
            tree_cost += best;
            deg[u]++;
            deg[parent[u]]++;
        }
        const int32_t *row = &inst.dist[u * n];
        const int32_t piu = pi[u];
        for (int32_t v = 1; v < n; ++v) {
            if (!in_mst[v]) {
                int32_t rc = row[v] + piu + pi[v];
                if (rc < key[v]) {
                    key[v] = rc;
                    parent[v] = u;
                }
            }
        }
    }

    // Connect vertex 0 via its two cheapest reduced-cost edges
    int32_t b1 = -1, b2 = -1;
    int32_t c1 = 0x3FFFFFFF, c2 = 0x3FFFFFFF;
    const int32_t *row0 = &inst.dist[0];
    for (int32_t v = 1; v < n; ++v) {
        int32_t rc = row0[v] + pi[0] + pi[v];
        if (rc < c1) {
            c2 = c1; b2 = b1;
            c1 = rc; b1 = v;
        } else if (rc < c2) {
            c2 = rc; b2 = v;
        }
    }
    root_e1 = b1;
    root_e2 = b2;
    deg[0] = 2;
    if (b1 >= 0) { deg[b1]++; tree_cost += c1; }
    if (b2 >= 0) { deg[b2]++; tree_cost += c2; }

    int64_t pi_sum = 0;
    for (int32_t i = 0; i < n; ++i) pi_sum += pi[i];
    return tree_cost - 2 * pi_sum;
}

void build_candidate_graph(TSPInstance &inst) {
    compute_distances_simd(inst);
    const int32_t n = inst.n;

    // Subgradient ascent for Held-Karp 1-tree lower bound (32 steps)
    int32_t parent[512];
    int32_t deg[512];
    int32_t prev_sub[512];
    int32_t best_pi[512];
    for (int32_t i = 0; i < n; ++i) {
        prev_sub[i] = 0;
        best_pi[i] = 0;
    }

    int64_t best_lb = -1;
    int32_t r1 = -1, r2 = -1;
    double d_pi[512];
    for (int32_t i = 0; i < n; ++i) d_pi[i] = 0.0;

    int64_t init_lb = compute_one_tree(inst, inst.pi, parent, deg, r1, r2);
    best_lb = init_lb;
    double lambda = 1.5;
    double ub_est = static_cast<double>(init_lb) * 1.12;

    for (int32_t it = 0; it < 48; ++it) {
        for (int32_t i = 0; i < n; ++i) {
            inst.pi[i] = static_cast<int32_t>(d_pi[i] >= 0 ? (d_pi[i] + 0.5) : (d_pi[i] - 0.5));
        }
        int64_t lb = compute_one_tree(inst, inst.pi, parent, deg, r1, r2);
        if (lb > best_lb) {
            best_lb = lb;
            for (int32_t i = 0; i < n; ++i) best_pi[i] = inst.pi[i];
            if (static_cast<double>(best_lb) * 1.04 > ub_est) {
                ub_est = static_cast<double>(best_lb) * 1.04;
            }
        }
        int64_t norm2 = 0;
        for (int32_t i = 0; i < n; ++i) {
            int32_t g = deg[i] - 2;
            norm2 += g * g;
        }
        if (norm2 == 0) break;
        double step = lambda * (ub_est - static_cast<double>(lb)) / static_cast<double>(norm2);
        for (int32_t i = 0; i < n; ++i) {
            int32_t g = deg[i] - 2;
            double dir = 0.7 * static_cast<double>(g) + 0.3 * static_cast<double>(prev_sub[i]);
            d_pi[i] += step * dir;
            prev_sub[i] = g;
        }
        if ((it % 6) == 5) lambda *= 0.78;
    }

    for (int32_t i = 0; i < n; ++i) inst.pi[i] = best_pi[i];
    inst.hk_lower_bound = best_lb;

    // Recompute final 1-tree edges under best_pi so they are guaranteed in candidate lists
    compute_one_tree(inst, inst.pi, parent, deg, r1, r2);

    // Build per-vertex candidate list: 1-tree edges + 4 quadrant-nearest + top alpha-nearest
    int32_t temp_idx[512];
    int32_t temp_alpha[512];
    uint8_t picked[512];

    for (int32_t i = 0; i < n; ++i) {
        const int32_t *row = &inst.dist[i * n];
        for (int32_t j = 0; j < n; ++j) picked[j] = 0;
        picked[i] = 1;
        int32_t k_out = 0;

        auto add_cand = [&](int32_t to) {
            if (to >= 0 && to < n && !picked[to] && k_out < MAX_CANDS) {
                picked[to] = 1;
                inst.cands[i][k_out].to = to;
                inst.cands[i][k_out].dist = row[to];
                inst.cands[i][k_out].alpha = row[to] + inst.pi[i] + inst.pi[to];
                k_out++;
            }
        };

        // 1. Include 1-tree edges incident to i
        if (i == 0) {
            add_cand(r1);
            add_cand(r2);
        } else {
            add_cand(parent[i]);
        }
        for (int32_t v = 1; v < n; ++v) {
            if (parent[v] == i) add_cand(v);
        }
        if (i == r1 || i == r2) add_cand(0);

        // 2. Include nearest neighbor in each of the 8 octants around i
        int32_t obest[8] = {-1, -1, -1, -1, -1, -1, -1, -1};
        int32_t odist[8] = {
            0x3FFFFFFF, 0x3FFFFFFF, 0x3FFFFFFF, 0x3FFFFFFF,
            0x3FFFFFFF, 0x3FFFFFFF, 0x3FFFFFFF, 0x3FFFFFFF
        };
        for (int32_t j = 0; j < n; ++j) {
            if (j == i) continue;
            float dx = inst.x[j] - inst.x[i];
            float dy = inst.y[j] - inst.y[i];
            float adx = dx < 0 ? -dx : dx;
            float ady = dy < 0 ? -dy : dy;
            int oct = (dx >= 0 ? 0 : 1) | (dy >= 0 ? 0 : 2) | (adx >= ady ? 0 : 4);
            if (row[j] < odist[oct]) {
                odist[oct] = row[j];
                obest[oct] = j;
            }
        }
        for (int q = 0; q < 8; ++q) add_cand(obest[q]);

        // 3. Fill remaining slots with lowest reduced-cost (alpha-proxy) neighbors
        int32_t m = 0;
        for (int32_t j = 0; j < n; ++j) {
            if (picked[j]) continue;
            temp_idx[m] = j;
            temp_alpha[m] = row[j] + inst.pi[i] + inst.pi[j];
            ++m;
        }
        int32_t rem = MAX_CANDS - k_out;
        if (m < rem) rem = m;
        for (int32_t k = 0; k < rem; ++k) {
            int32_t best = k;
            for (int32_t t = k + 1; t < m; ++t) {
                if (temp_alpha[t] < temp_alpha[best] ||
                    (temp_alpha[t] == temp_alpha[best] && row[temp_idx[t]] < row[temp_idx[best]])) {
                    best = t;
                }
            }
            if (best != k) {
                int32_t ti = temp_idx[k]; temp_idx[k] = temp_idx[best]; temp_idx[best] = ti;
                int32_t ta = temp_alpha[k]; temp_alpha[k] = temp_alpha[best]; temp_alpha[best] = ta;
            }
            add_cand(temp_idx[k]);
        }
        inst.cand_count[i] = k_out;
    }
}

} // namespace tsp
