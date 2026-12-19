#include "spec.h"
#include "glorp_shim.h"

static LapGraph *make_barbell_graph(int32_t clique_sz, int32_t bridges, uint64_t seed) {
    int32_t n = clique_sz * 2;
    int32_t max_m = clique_sz * (clique_sz - 1) + bridges;
    WEdge *edges = (WEdge *)glorp_malloc((size_t)max_m * sizeof(WEdge));
    int32_t m = 0;
    uint64_t rng = seed;
    for (int32_t c = 0; c < 2; ++c) {
        int32_t base = c * clique_sz;
        for (int32_t i = 0; i < clique_sz; ++i) {
            for (int32_t j = i + 1; j < clique_sz; ++j) {
                double w = 1.0 + (double)(glorp_splitmix64(&rng) % 7ULL) * 0.5;
                edges[m++] = (WEdge){base + i, base + j, w};
            }
        }
    }
    for (int32_t b = 0; b < bridges; ++b) {
        edges[m++] = (WEdge){b % clique_sz, clique_sz + ((b * 3) % clique_sz), 2.5 + (double)b};
    }
    return build_lap_graph(n, edges, m);
}

static LapGraph *make_sbm_graph(int32_t clusters, int32_t sz, uint64_t seed) {
    int32_t n = clusters * sz;
    int32_t max_m = clusters * sz * sz + clusters * 32;
    WEdge *edges = (WEdge *)glorp_malloc((size_t)max_m * sizeof(WEdge));
    int32_t m = 0;
    uint64_t rng = seed;
    for (int32_t u = 0; u < n; ++u) {
        for (int32_t v = u + 1; v < n; ++v) {
            int32_t cu = u / sz;
            int32_t cv = v / sz;
            uint64_t r = glorp_splitmix64(&rng) % 100ULL;
            if (cu == cv) {
                if (r < 65ULL || v == u + 1) {
                    edges[m++] = (WEdge){u, v, 1.0 + (double)(r % 5ULL)};
                }
            } else if (r < 8ULL) {
                edges[m++] = (WEdge){u, v, 0.5 + (double)(r % 3ULL) * 0.25};
            }
        }
    }
    return build_lap_graph(n, edges, m);
}

static LapGraph *make_dense_torus_chords(int32_t rows, int32_t cols, uint64_t seed) {
    int32_t n = rows * cols;
    int32_t max_m = n * 10;
    WEdge *edges = (WEdge *)glorp_malloc((size_t)max_m * sizeof(WEdge));
    int32_t m = 0;
    uint64_t rng = seed;
    for (int32_t r = 0; r < rows; ++r) {
        for (int32_t c = 0; c < cols; ++c) {
            int32_t u = r * cols + c;
            int32_t right = r * cols + ((c + 1) % cols);
            int32_t down = ((r + 1) % rows) * cols + c;
            edges[m++] = (WEdge){u, right, 1.5 + (double)(glorp_splitmix64(&rng) % 4ULL)};
            edges[m++] = (WEdge){u, down, 1.5 + (double)(glorp_splitmix64(&rng) % 4ULL)};
            for (int32_t k = 0; k < 5; ++k) {
                int32_t v = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
                if (v != u) {
                    edges[m++] = (WEdge){u, v, 0.75 + (double)(glorp_splitmix64(&rng) % 5ULL) * 0.5};
                }
            }
        }
    }
    return build_lap_graph(n, edges, m);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    LapGraph *g1 = make_barbell_graph(36, 3, 0x1122334455667788ULL);
    SparsifyResult r1 = run_spectral_sparsify(g1, 0.35, 16, 0x99aabbccddeeff00ULL);
    h = glorp_fnv1a64_u64(h, r1.digest);

    LapGraph *g2 = make_sbm_graph(3, 40, 0xdeadbeefcafebabeULL);
    SparsifyResult r2 = run_spectral_sparsify(g2, 0.35, 18, 0x0123456789abcdefULL);
    h = glorp_fnv1a64_u64(h, r2.digest);

    LapGraph *g3 = make_dense_torus_chords(12, 12, 0x5555aaaa3333ccccULL);
    SparsifyResult r3 = run_spectral_sparsify(g3, 0.40, 16, 0xfedcba9876543210ULL);
    h = glorp_fnv1a64_u64(h, r3.digest);

    return h;
}
