#include "ek_flow.h"

static EkNetwork *build_bipartite_matching(int32_t left_n, int32_t right_n, int32_t deg, uint64_t seed) {
    int32_t n = left_n + right_n + 2;
    int32_t s = 0, t = n - 1;
    EkNetwork *net = ek_net_create(n, s, t);
    uint64_t rng = seed;

    for (int32_t i = 0; i < left_n; ++i) {
        int32_t u = 1 + i;
        int64_t cap = 1 + (int64_t)(glorp_splitmix64(&rng) % 4ULL);
        ek_net_add_edge(net, s, u, cap);
        for (int32_t k = 0; k < deg; ++k) {
            int32_t j = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)right_n);
            int64_t ec = 1 + (int64_t)(glorp_splitmix64(&rng) % 3ULL);
            ek_net_add_edge(net, u, 1 + left_n + j, ec);
        }
    }
    for (int32_t j = 0; j < right_n; ++j) {
        int64_t cap = 1 + (int64_t)(glorp_splitmix64(&rng) % 4ULL);
        ek_net_add_edge(net, 1 + left_n + j, t, cap);
    }
    return net;
}

static EkNetwork *build_layered_capacity_net(int32_t layers, int32_t width, uint64_t seed) {
    int32_t n = layers * width + 2;
    int32_t s = 0, t = n - 1;
    EkNetwork *net = ek_net_create(n, s, t);
    uint64_t rng = seed;

    for (int32_t i = 0; i < width; ++i) {
        ek_net_add_edge(net, s, 1 + i, 25 + (int64_t)(glorp_splitmix64(&rng) % 40ULL));
        ek_net_add_edge(net, 1 + (layers - 1) * width + i, t, 25 + (int64_t)(glorp_splitmix64(&rng) % 40ULL));
    }
    for (int32_t l = 0; l + 1 < layers; ++l) {
        for (int32_t i = 0; i < width; ++i) {
            int32_t u = 1 + l * width + i;
            for (int32_t k = 0; k < 3; ++k) {
                int32_t j = (i + k + (int32_t)(glorp_splitmix64(&rng) % 3ULL)) % width;
                int64_t raw = 4 + (int64_t)(glorp_splitmix64(&rng) % 32ULL);
                if (((l + i + k) % 23) == 0) raw = -raw; // exercise Wasm 3.0 exception guard
                ek_net_add_edge(net, u, 1 + (l + 1) * width + j, raw);
            }
            if (i + 1 < width) {
                ek_net_add_edge(net, u, u + 1, 5 + (int64_t)(glorp_splitmix64(&rng) % 10ULL));
            }
        }
    }
    return net;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    for (int i = 0; i < 4; ++i) {
        EkNetwork *net = 0;
        if (i == 0) net = build_bipartite_matching(140, 140, 5, 0x1111222233334444ULL);
        else if (i == 1) net = build_bipartite_matching(200, 180, 6, 0x5555666677778888ULL);
        else if (i == 2) net = build_layered_capacity_net(14, 16, 0x9999aaaabbbbccccULL);
        else net = build_layered_capacity_net(20, 18, 0xddddeeeeffff0001ULL);

        EkResult r = ek_solve_and_verify(net, 0xabcdef0123456789ULL + (uint64_t)i);
        h = glorp_fnv1a64_u64(h, (uint64_t)r.max_flow);
        h = glorp_fnv1a64_u64(h, (uint64_t)r.min_cut);
        h = glorp_fnv1a64_u64(h, r.augmentations);
        h = glorp_fnv1a64_u64(h, r.bfs_visits);
        h = glorp_fnv1a64_u64(h, r.s_side_count);
        h = glorp_fnv1a64_u64(h, r.simd_digest);
    }

    return h;
}
