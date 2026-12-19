#include "sssp.hpp"

static CsrGraph gen_grid_road(uint32_t rows, uint32_t cols, uint64_t max_w, uint64_t seed) {
    uint32_t n = rows * cols;
    PodVec<RawWeightedEdge> edges;
    uint64_t rng = seed;
    for (uint32_t r = 0; r < rows; ++r) {
        for (uint32_t c = 0; c < cols; ++c) {
            uint32_t u = r * cols + c;
            if (c + 1 < cols) {
                uint64_t w = 1 + (glorp_splitmix64(&rng) % max_w);
                uint32_t v = r * cols + c + 1;
                edges.push_back({u, v, w});
                edges.push_back({v, u, w});
            }
            if (r + 1 < rows) {
                uint64_t w = 1 + (glorp_splitmix64(&rng) % max_w);
                uint32_t v = (r + 1) * cols + c;
                edges.push_back({u, v, w});
                edges.push_back({v, u, w});
            }
            if (r + 1 < rows && c + 1 < cols && ((r + c) & 1u) == 0u) {
                uint64_t w = 2 + (glorp_splitmix64(&rng) % max_w);
                uint32_t v = (r + 1) * cols + c + 1;
                edges.push_back({u, v, w});
            }
        }
    }
    return build_csr_graph(n, 0, edges.data, edges.sz);
}

static CsrGraph gen_layered_zero_edges(uint32_t layers, uint32_t width, uint64_t max_w, uint64_t seed) {
    uint32_t n = layers * width;
    PodVec<RawWeightedEdge> edges;
    uint64_t rng = seed;
    for (uint32_t l = 0; l + 1 < layers; ++l) {
        for (uint32_t i = 0; i < width; ++i) {
            uint32_t u = l * width + i;
            for (uint32_t k = 0; k < 4; ++k) {
                uint32_t j = static_cast<uint32_t>(glorp_splitmix64(&rng) % width);
                uint64_t raw = glorp_splitmix64(&rng) % (max_w + 1);
                // Test zero-weight edges and negative-weight sanitization via Wasm 3.0 exn guard
                int64_t signed_w = ((i + k) % 19 == 0) ? -static_cast<int64_t>(raw) : static_cast<int64_t>(raw);
                uint64_t w = static_cast<uint64_t>(sssp_guard_weight_exn(signed_w, static_cast<int32_t>(edges.sz)));
                edges.push_back({u, (l + 1) * width + j, w});
            }
            if (i + 1 < width) {
                edges.push_back({u, l * width + i + 1, 0}); // zero-weight intra-layer shortcut
            }
        }
    }
    return build_csr_graph(n, 0, edges.data, edges.sz);
}

static CsrGraph gen_wide_dynamic_range_road(uint32_t n, uint32_t m_target, uint64_t seed) {
    PodVec<RawWeightedEdge> edges;
    uint64_t rng = seed;
    // Backbone path with exponentially varying bit-widths (exercises all 64 radix buckets)
    for (uint32_t i = 0; i + 1 < n; ++i) {
        uint32_t shift = (i * 7u) % 38u;
        uint64_t w = (1ULL << shift) + (glorp_splitmix64(&rng) & ((1ULL << shift) - 1ULL));
        edges.push_back({i, i + 1, w});
    }
    while (edges.sz < m_target) {
        uint32_t u = static_cast<uint32_t>(glorp_splitmix64(&rng) % n);
        uint32_t v = static_cast<uint32_t>(glorp_splitmix64(&rng) % n);
        if (u == v) continue;
        uint32_t shift = static_cast<uint32_t>(glorp_splitmix64(&rng) % 42u);
        uint64_t w = (1ULL << shift) ^ (glorp_splitmix64(&rng) & 0xFFFFFULL);
        if (w == 0) w = 1;
        edges.push_back({u, v, w});
    }
    return build_csr_graph(n, 0, edges.data, edges.sz);
}

static CsrGraph gen_powerlaw_hubs(uint32_t n, uint32_t edges_per_node, uint64_t seed) {
    PodVec<RawWeightedEdge> edges;
    uint64_t rng = seed;
    for (uint32_t u = 0; u < n; ++u) {
        for (uint32_t k = 0; k < edges_per_node; ++k) {
            uint64_t r = glorp_splitmix64(&rng);
            uint32_t v = ((r & 3u) == 0u)
                ? static_cast<uint32_t>(r % 16u) // prefer low-index hub nodes
                : static_cast<uint32_t>((r >> 4) % n);
            if (u == v) v = (v + 1) % n;
            uint32_t bit = static_cast<uint32_t>((r >> 20) % 36u);
            uint64_t w = ((r >> 24) & 0xFFFFFFULL) + (1ULL << bit);
            edges.push_back({u, v, w});
        }
    }
    return build_csr_graph(n, 0, edges.data, edges.sz);
}

uint32_t build_sssp_corpus(CorpusEntry* out, uint32_t max_entries) {
    uint32_t count = 0;
    if (count < max_entries) out[count++] = {gen_grid_road(32, 32, 17, 0x1111222233334444ULL), true};
    if (count < max_entries) out[count++] = {gen_layered_zero_edges(30, 20, 48, 0x5555666677778888ULL), true};
    if (count < max_entries) out[count++] = {gen_wide_dynamic_range_road(1400, 6200, 0x9999aaaabbbbccccULL), false};
    if (count < max_entries) out[count++] = {gen_powerlaw_hubs(1000, 5, 0xddddeeeeffff0001ULL), false};
    return count;
}
