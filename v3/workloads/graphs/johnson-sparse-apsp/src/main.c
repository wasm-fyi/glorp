#include "johnson.h"
#include "glorp_shim.h"
#include <stdlib.h>

static uint32_t rng_next(uint64_t *s) {
    return (uint32_t)(glorp_splitmix64(s) >> 16);
}

static SparseGraph gen_potential_shifted_sparse(uint64_t seed, uint32_t n, uint32_t avg_deg) {
    int32_t *pot = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    for (uint32_t i = 0; i < n; i++) {
        pot[i] = (int32_t)(rng_next(&seed) % 400) - 200;
    }
    uint32_t m = n * avg_deg;
    WeightedDirEdge *edges = (WeightedDirEdge *)malloc((size_t)m * sizeof(WeightedDirEdge));
    for (uint32_t i = 0; i < m; i++) {
        uint32_t u = (i < n) ? i : (rng_next(&seed) % n);
        uint32_t v = (i < n) ? ((i + 1) % n) : (rng_next(&seed) % n);
        if (u == v) v = (v + 1) % n;
        int32_t nonneg_base = 5 + (int32_t)(rng_next(&seed) % 120);
        // True edge weight w(u,v) = base + pot[u] - pot[v] can be negative,
        // while cycle sums remain strictly >= sum(nonneg_base) > 0.
        int32_t w = nonneg_base + pot[u] - pot[v];
        edges[i] = (WeightedDirEdge){u, v, w};
    }
    SparseGraph g = build_sparse_graph(n, edges, m);
    free(pot);
    free(edges);
    return g;
}

static SparseGraph gen_grid_with_shortcuts(uint64_t seed, uint32_t rows, uint32_t cols) {
    uint32_t n = rows * cols;
    int32_t *pot = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    for (uint32_t i = 0; i < n; i++) {
        pot[i] = (int32_t)(rng_next(&seed) % 250) - 125;
    }
    uint32_t max_m = n * 4;
    WeightedDirEdge *edges = (WeightedDirEdge *)malloc((size_t)max_m * sizeof(WeightedDirEdge));
    uint32_t m = 0;
    for (uint32_t r = 0; r < rows; r++) {
        for (uint32_t c = 0; c < cols; c++) {
            uint32_t u = r * cols + c;
            if (c + 1 < cols) {
                uint32_t v = u + 1;
                edges[m++] = (WeightedDirEdge){u, v, 10 + (int32_t)(rng_next(&seed) % 40) + pot[u] - pot[v]};
                edges[m++] = (WeightedDirEdge){v, u, 12 + (int32_t)(rng_next(&seed) % 40) + pot[v] - pot[u]};
            }
            if (r + 1 < rows) {
                uint32_t v = u + cols;
                edges[m++] = (WeightedDirEdge){u, v, 15 + (int32_t)(rng_next(&seed) % 50) + pot[u] - pot[v]};
            }
            if (((r + c) & 3) == 0) {
                uint32_t v = rng_next(&seed) % n;
                if (u != v) {
                    edges[m++] = (WeightedDirEdge){u, v, 8 + (int32_t)(rng_next(&seed) % 80) + pot[u] - pot[v]};
                }
            }
        }
    }
    SparseGraph g = build_sparse_graph(n, edges, m);
    free(pot);
    free(edges);
    return g;
}

static SparseGraph gen_neg_cycle_probe(void) {
    WeightedDirEdge edges[6] = {
        {0, 1, 5},
        {1, 2, -3},
        {2, 3, 2},
        {3, 1, -1}, /* cycle 1->2->3->1 = -2 < 0 */
        {0, 4, 10},
        {4, 5, 3},
    };
    return build_sparse_graph(6, edges, 6);
}

uint64_t benchmark(void) {
    uint64_t h = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < 2; round++) {
        glorp_heap_reset();
        uint64_t seed = 0x4a4f484e534f4e31ULL ^ ((uint64_t)round * 0x9e3779b97f4a7c15ULL);

        SparseGraph g1 = gen_potential_shifted_sparse(seed, 220, 4);
        JohnsonReport r1 = solve_johnson_apsp(&g1);
        if (r1.has_negative_cycle) __builtin_trap();
        h = glorp_fnv1a64_u64(h, r1.reachable_pairs);
        h = glorp_fnv1a64_u64(h, (uint64_t)r1.diameter);
        h = glorp_fnv1a64_u64(h, (uint64_t)r1.min_dist);
        h = glorp_fnv1a64_u64(h, r1.sum_hash);
        h = glorp_fnv1a64_u64(h, r1.digest);

        SparseGraph g2 = gen_grid_with_shortcuts(seed + 41, 14, 14);
        JohnsonReport r2 = solve_johnson_apsp(&g2);
        if (r2.has_negative_cycle) __builtin_trap();
        h = glorp_fnv1a64_u64(h, r2.reachable_pairs);
        h = glorp_fnv1a64_u64(h, (uint64_t)r2.diameter);
        h = glorp_fnv1a64_u64(h, (uint64_t)r2.min_dist);
        h = glorp_fnv1a64_u64(h, r2.digest);

        SparseGraph g_neg = gen_neg_cycle_probe();
        JohnsonReport r_neg = solve_johnson_apsp(&g_neg);
        if (!r_neg.has_negative_cycle) __builtin_trap();
        h = glorp_fnv1a64_u64(h, r_neg.has_negative_cycle);
        h = glorp_fnv1a64_u64(h, r_neg.digest);
    }

    return h;
}
