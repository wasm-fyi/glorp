#include "oracle.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static GraphCSR make_shortcut_grid(int32_t rows, int32_t cols, uint64_t seed) {
    int32_t n = rows * cols;
    int32_t max_m = n * 5;
    Edge *edges = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(max_m) * sizeof(Edge)));
    int32_t m = 0;
    uint64_t rng = seed;
    for (int32_t r = 0; r < rows; ++r) {
        for (int32_t c = 0; c < cols; ++c) {
            int32_t u = r * cols + c;
            if (c + 1 < cols) {
                edges[m++] = {u, u + 1, static_cast<int32_t>((glorp_splitmix64(&rng) % 25) + 2)};
            }
            if (r + 1 < rows) {
                edges[m++] = {u, u + cols, static_cast<int32_t>((glorp_splitmix64(&rng) % 25) + 2)};
            }
            if (r + 1 < rows && c + 1 < cols && ((r + c) & 1) == 0) {
                edges[m++] = {u, u + cols + 1, static_cast<int32_t>((glorp_splitmix64(&rng) % 35) + 5)};
            }
            // Long-range expander chord every 7th vertex
            if ((u % 7) == 0) {
                int32_t jump = static_cast<int32_t>((glorp_splitmix64(&rng) % static_cast<uint64_t>(n)));
                if (jump != u) {
                    edges[m++] = {u, jump, static_cast<int32_t>((glorp_splitmix64(&rng) % 40) + 10)};
                }
            }
        }
    }
    return build_csr(n, edges, m);
}

static GraphCSR make_dense_clustered(int32_t clusters, int32_t sz, uint64_t seed) {
    int32_t n = clusters * sz;
    int32_t max_m = clusters * sz * sz + clusters * 8;
    Edge *edges = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(max_m) * sizeof(Edge)));
    int32_t m = 0;
    uint64_t rng = seed;
    for (int32_t cl = 0; cl < clusters; ++cl) {
        int32_t base = cl * sz;
        for (int32_t i = 0; i < sz; ++i) {
            for (int32_t j = i + 1; j < sz; ++j) {
                if (((i + j) % 2 == 0) || j == i + 1) {
                    edges[m++] = {base + i, base + j, static_cast<int32_t>((glorp_splitmix64(&rng) % 30) + 1)};
                }
            }
        }
        int32_t nxt = ((cl + 1) % clusters) * sz;
        for (int32_t b = 0; b < 3; ++b) {
            edges[m++] = {base + ((b * 5) % sz), nxt + ((b * 3 + 1) % sz), static_cast<int32_t>((glorp_splitmix64(&rng) % 50) + 15)};
        }
    }
    return build_csr(n, edges, m);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    GraphCSR g1 = make_shortcut_grid(12, 12, 0x123456789abcdef0ULL);
    h = glorp_fnv1a64_u64(h, evaluate_oracle_and_spanner(g1, 2, 0xaa11bb22cc33dd44ULL, true));
    h = glorp_fnv1a64_u64(h, evaluate_oracle_and_spanner(g1, 3, 0xee55ff6600778899ULL, true));

    GraphCSR g2 = make_dense_clustered(10, 22, 0x0f1e2d3c4b5a6978ULL);
    h = glorp_fnv1a64_u64(h, evaluate_oracle_and_spanner(g2, 2, 0x13579bdf2468ace0ULL, false));
    h = glorp_fnv1a64_u64(h, evaluate_oracle_and_spanner(g2, 3, 0xfedcba9876543210ULL, true));

    GraphCSR g3 = make_shortcut_grid(16, 18, 0xdeadbeef12345678ULL);
    h = glorp_fnv1a64_u64(h, evaluate_oracle_and_spanner(g3, 3, 0x246813579bdf0246ULL, false));

    return h;
}
