#include "euler.hpp"

static void build_pure_eulerian_multigraph(MultiGraph& g, uint32_t n, uint32_t cycles, uint64_t seed) {
    g.init(n);
    uint64_t rng = seed;
    // Overlay closed cycles so every vertex automatically has even degree and is connected
    for (uint32_t i = 0; i < n; ++i) {
        g.add_edge(i, (i + 1) % n, 10 + static_cast<uint32_t>(glorp_splitmix64(&rng) % 50ULL));
    }
    for (uint32_t c = 0; c < cycles; ++c) {
        uint32_t len = 4 + static_cast<uint32_t>(glorp_splitmix64(&rng) % 9ULL);
        uint32_t start = static_cast<uint32_t>(glorp_splitmix64(&rng) % n);
        uint32_t prev = start;
        for (uint32_t s = 1; s < len; ++s) {
            uint32_t nxt = static_cast<uint32_t>(glorp_splitmix64(&rng) % n);
            if (nxt == prev) nxt = (nxt + 1) % n;
            g.add_edge(prev, nxt, 5 + static_cast<uint32_t>(glorp_splitmix64(&rng) % 80ULL));
            prev = nxt;
        }
        g.add_edge(prev, start, 5 + static_cast<uint32_t>(glorp_splitmix64(&rng) % 80ULL));
    }
}

static void build_chinese_postman_grid(MultiGraph& g, uint32_t rows, uint32_t cols, uint64_t seed) {
    uint32_t n = rows * cols;
    g.init(n);
    uint64_t rng = seed;
    for (uint32_t r = 0; r < rows; ++r) {
        for (uint32_t c = 0; c < cols; ++c) {
            uint32_t u = r * cols + c;
            if (c + 1 < cols) {
                g.add_edge(u, u + 1, 10 + static_cast<uint32_t>(glorp_splitmix64(&rng) % 60ULL));
            }
            if (r + 1 < rows) {
                g.add_edge(u, (r + 1) * cols + c, 10 + static_cast<uint32_t>(glorp_splitmix64(&rng) % 60ULL));
            }
        }
    }
}

static EulerTourResult run_debruijn_directed_euler(uint32_t k, uint64_t seed) {
    // Directed De Bruijn graph B(2, k): 2^(k-1) nodes, 2^k directed edges, all in_deg == out_deg == 2
    uint32_t n = 1u << (k - 1u);
    uint32_t m = 1u << k;
    WeightedEdge* edges = static_cast<WeightedEdge*>(glorp_malloc(m * sizeof(WeightedEdge)));
    uint32_t mask = n - 1u;
    uint64_t rng = seed;
    for (uint32_t i = 0; i < m; ++i) {
        uint32_t u = i >> 1u;
        uint32_t v = i & mask;
        edges[i] = {u, v, 1 + static_cast<uint32_t>(glorp_splitmix64(&rng) % 20ULL)};
    }
    return solve_directed_hierholzer(n, edges, m, 0, seed);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    // 1. Pure Eulerian multigraph (Hierholzer O(E))
    MultiGraph g1;
    build_pure_eulerian_multigraph(g1, 240, 260, 0x1111222233334444ULL);
    EulerTourResult r1 = solve_hierholzer_and_cpp(g1, 0, 0xaaaa111122223333ULL);
    h = glorp_fnv1a64_u64(h, r1.tour_weight);
    h = glorp_fnv1a64_u64(h, r1.edge_count);
    h = glorp_fnv1a64_u64(h, r1.digest);

    // 2. Chinese Postman on 5x4 grid (has 10 odd-degree boundary vertices)
    MultiGraph g2;
    build_chinese_postman_grid(g2, 5, 4, 0x5555666677778888ULL);
    EulerTourResult r2 = solve_hierholzer_and_cpp(g2, 0, 0xbbbb444455556666ULL);
    h = glorp_fnv1a64_u64(h, r2.original_weight);
    h = glorp_fnv1a64_u64(h, r2.added_weight);
    h = glorp_fnv1a64_u64(h, r2.tour_weight);
    h = glorp_fnv1a64_u64(h, r2.digest);

    // 3. Chinese Postman on 6x5 grid (has 14 odd-degree boundary vertices -> 2^14 DP!)
    MultiGraph g3;
    build_chinese_postman_grid(g3, 6, 5, 0x9999aaaabbbbccccULL);
    EulerTourResult r3 = solve_hierholzer_and_cpp(g3, 0, 0xcccc777788889999ULL);
    h = glorp_fnv1a64_u64(h, r3.original_weight);
    h = glorp_fnv1a64_u64(h, r3.added_weight);
    h = glorp_fnv1a64_u64(h, r3.tour_weight);
    h = glorp_fnv1a64_u64(h, r3.digest);

    // 4. Directed De Bruijn B(2, 11) Eulerian circuit (1024 vertices, 2048 edges)
    EulerTourResult r4 = run_debruijn_directed_euler(11, 0xddddeeeeffff0001ULL);
    h = glorp_fnv1a64_u64(h, r4.tour_weight);
    h = glorp_fnv1a64_u64(h, r4.edge_count);
    h = glorp_fnv1a64_u64(h, r4.digest);

    return h;
}
