#include "sw.h"
#include "glorp_shim.h"

static DenseWeightedGraph *build_two_clique_bridge(int32_t half, int32_t bridge_w, uint64_t seed) {
    int32_t n = half * 2;
    DenseWeightedGraph *g = make_dense_graph(n);
    uint64_t rng = seed;
    for (int32_t c = 0; c < 2; ++c) {
        int32_t base = c * half;
        for (int32_t i = 0; i < half; ++i) {
            for (int32_t j = i + 1; j < half; ++j) {
                int32_t w = 20 + (int32_t)(glorp_splitmix64(&rng) % 15ULL);
                add_undirected_weight(g, base + i, base + j, w);
            }
        }
    }
    add_undirected_weight(g, 0, half, bridge_w);
    add_undirected_weight(g, 1, half + 1, bridge_w + 3);
    return g;
}

static DenseWeightedGraph *build_weighted_torus(int32_t rows, int32_t cols, uint64_t seed) {
    int32_t n = rows * cols;
    DenseWeightedGraph *g = make_dense_graph(n);
    uint64_t rng = seed;
    for (int32_t r = 0; r < rows; ++r) {
        for (int32_t c = 0; c < cols; ++c) {
            int32_t u = r * cols + c;
            int32_t rgt = r * cols + ((c + 1) % cols);
            int32_t dwn = ((r + 1) % rows) * cols + c;
            add_undirected_weight(g, u, rgt, 5 + (int32_t)(glorp_splitmix64(&rng) % 25ULL));
            add_undirected_weight(g, u, dwn, 5 + (int32_t)(glorp_splitmix64(&rng) % 25ULL));
        }
    }
    return g;
}

static DenseWeightedGraph *build_multi_community(int32_t comms, int32_t sz, uint64_t seed) {
    int32_t n = comms * sz;
    DenseWeightedGraph *g = make_dense_graph(n);
    uint64_t rng = seed;
    for (int32_t u = 0; u < n; ++u) {
        for (int32_t v = u + 1; v < n; ++v) {
            int32_t cu = u / sz;
            int32_t cv = v / sz;
            uint64_t r = glorp_splitmix64(&rng);
            if (cu == cv) {
                if ((r % 10ULL) < 7ULL || v == u + 1) {
                    add_undirected_weight(g, u, v, 12 + (int32_t)(r % 20ULL));
                }
            } else if ((r % 100ULL) < 12ULL) {
                add_undirected_weight(g, u, v, 1 + (int32_t)(r % 5ULL));
            }
        }
    }
    return g;
}

static uint64_t fold_result(uint64_t h, MinCutResult r) {
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)r.min_cut);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)r.verified_cut);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)r.side_a_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)r.side_b_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)r.min_degree);
    h = glorp_fnv1a64_u64(h, r.part_hash);
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    h = fold_result(h, solve_stoer_wagner(build_two_clique_bridge(28, 17, 0x1111222233334444ULL)));
    h = fold_result(h, solve_stoer_wagner(build_weighted_torus(8, 8, 0x5555666677778888ULL)));
    h = fold_result(h, solve_stoer_wagner(build_weighted_torus(10, 10, 0x9999aaaabbbbccccULL)));
    h = fold_result(h, solve_stoer_wagner(build_multi_community(4, 24, 0xdeadbeefcafebabeULL)));
    h = fold_result(h, solve_stoer_wagner(build_two_clique_bridge(48, 31, 0x0123456789abcdefULL)));

    return h;
}
