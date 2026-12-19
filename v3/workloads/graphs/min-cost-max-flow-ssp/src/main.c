#include "mcmf.h"
#include "glorp_shim.h"
#include <stdlib.h>

static uint32_t rng_next(uint64_t *s) {
    return (uint32_t)(glorp_splitmix64(s) >> 16);
}

static FlowNet gen_transportation_bipartite(uint64_t seed, uint32_t suppliers, uint32_t consumers, uint32_t *out_s, uint32_t *out_t) {
    uint32_t n = suppliers + consumers + 2;
    uint32_t s = 0, t = n - 1;
    uint32_t max_e = suppliers + consumers + suppliers * 6 + 8;
    FlowNet net = net_create(n, max_e);

    for (uint32_t i = 0; i < suppliers; i++) {
        int32_t cap = 15 + (int32_t)(rng_next(&seed) % 35);
        int32_t cost = (int32_t)(rng_next(&seed) % 10);
        net_add_edge(&net, s, 1 + i, cap, cost);
    }
    for (uint32_t j = 0; j < consumers; j++) {
        int32_t cap = 12 + (int32_t)(rng_next(&seed) % 30);
        net_add_edge(&net, 1 + suppliers + j, t, cap, 0);
    }
    for (uint32_t i = 0; i < suppliers; i++) {
        for (uint32_t k = 0; k < 5; k++) {
            uint32_t j = (i * 3 + k + (rng_next(&seed) % consumers)) % consumers;
            int32_t cap = 5 + (int32_t)(rng_next(&seed) % 20);
            // DAG from suppliers to consumers allows negative rebate edges safely!
            int32_t cost = (int32_t)(rng_next(&seed) % 90) - 25;
            net_add_edge(&net, 1 + i, 1 + suppliers + j, cap, cost);
        }
    }
    *out_s = s;
    *out_t = t;
    return net;
}

static FlowNet gen_convex_grid_routing(uint64_t seed, uint32_t rows, uint32_t cols, uint32_t *out_s, uint32_t *out_t) {
    uint32_t n = rows * cols;
    uint32_t max_e = n * 6;
    FlowNet net = net_create(n, max_e);

    for (uint32_t r = 0; r < rows; r++) {
        for (uint32_t c = 0; c < cols; c++) {
            uint32_t u = r * cols + c;
            if (c + 1 < cols) {
                int32_t base_cost = 4 + (int32_t)(rng_next(&seed) % 20);
                // Piecewise-linear convex congestion cost (2 parallel lanes)
                net_add_edge(&net, u, u + 1, 8 + (int32_t)(rng_next(&seed) % 8), base_cost);
                net_add_edge(&net, u, u + 1, 12, base_cost * 3);
            }
            if (r + 1 < rows) {
                int32_t base_cost = 5 + (int32_t)(rng_next(&seed) % 25);
                net_add_edge(&net, u, u + cols, 10 + (int32_t)(rng_next(&seed) % 10), base_cost);
            }
            if (r + 1 < rows && c + 1 < cols && ((r + c) & 1) == 0) {
                net_add_edge(&net, u, u + cols + 1, 6, 12 + (int32_t)(rng_next(&seed) % 15));
            }
        }
    }
    *out_s = 0;
    *out_t = n - 1;
    return net;
}

static FlowNet gen_layered_schedule_net(uint64_t seed, uint32_t layers, uint32_t width, uint32_t *out_s, uint32_t *out_t) {
    uint32_t n = layers * width + 2;
    uint32_t s = 0, t = n - 1;
    uint32_t max_e = layers * width * 4 + 2 * width;
    FlowNet net = net_create(n, max_e);

    for (uint32_t w = 0; w < width; w++) {
        net_add_edge(&net, s, 1 + w, 20 + (int32_t)(rng_next(&seed) % 20), 1);
        net_add_edge(&net, 1 + (layers - 1) * width + w, t, 20 + (int32_t)(rng_next(&seed) % 20), 1);
    }
    for (uint32_t l = 0; l + 1 < layers; l++) {
        for (uint32_t w = 0; w < width; w++) {
            uint32_t u = 1 + l * width + w;
            for (uint32_t k = 0; k < 3; k++) {
                uint32_t nw = (w + k + (rng_next(&seed) % 2)) % width;
                uint32_t v = 1 + (l + 1) * width + nw;
                int32_t cap = 6 + (int32_t)(rng_next(&seed) % 16);
                int32_t cost = (int32_t)(rng_next(&seed) % 50) - 10;
                net_add_edge(&net, u, v, cap, cost);
            }
        }
    }
    *out_s = s;
    *out_t = t;
    return net;
}

uint64_t benchmark(void) {
    uint64_t h = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < 2; round++) {
        glorp_heap_reset();
        uint64_t seed = 0x4d434d4653535031ULL ^ ((uint64_t)round * 0x9e3779b97f4a7c15ULL);
        uint32_t s = 0, t = 0;

        FlowNet n1 = gen_transportation_bipartite(seed, 48, 56, &s, &t);
        McmfReport r1 = solve_mcmf_ssp(&n1, s, t, 1000000);
        h = glorp_fnv1a64_u64(h, (uint64_t)r1.total_flow);
        h = glorp_fnv1a64_u64(h, (uint64_t)r1.total_cost);
        h = glorp_fnv1a64_u64(h, r1.augment_steps);
        h = glorp_fnv1a64_u64(h, r1.saturated_edges);
        h = glorp_fnv1a64_u64(h, r1.digest);

        FlowNet n2 = gen_convex_grid_routing(seed + 13, 14, 14, &s, &t);
        McmfReport r2 = solve_mcmf_ssp(&n2, s, t, 1000000);
        h = glorp_fnv1a64_u64(h, (uint64_t)r2.total_flow);
        h = glorp_fnv1a64_u64(h, (uint64_t)r2.total_cost);
        h = glorp_fnv1a64_u64(h, r2.augment_steps);
        h = glorp_fnv1a64_u64(h, r2.digest);

        FlowNet n3 = gen_layered_schedule_net(seed + 29, 12, 16, &s, &t);
        McmfReport r3 = solve_mcmf_ssp(&n3, s, t, 220);
        h = glorp_fnv1a64_u64(h, (uint64_t)r3.total_flow);
        h = glorp_fnv1a64_u64(h, (uint64_t)r3.total_cost);
        h = glorp_fnv1a64_u64(h, r3.saturated_edges);
        h = glorp_fnv1a64_u64(h, r3.digest);
    }

    return h;
}
