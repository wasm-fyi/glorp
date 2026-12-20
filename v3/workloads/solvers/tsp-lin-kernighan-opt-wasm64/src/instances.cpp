#include "instances.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace tsp {

static void alloc_coords(TSPInstance &inst, int32_t n) {
    inst.n = n;
    inst.optimal_hint = 0;
    // Pad allocation to multiple of 4 for aligned/safe SIMD loads
    size_t padded = static_cast<size_t>((n + 3) & ~3);
    inst.x = static_cast<float *>(glorp_calloc(padded, sizeof(float)));
    inst.y = static_cast<float *>(glorp_calloc(padded, sizeof(float)));
}

void build_grid_8x8(TSPInstance &inst) {
    alloc_coords(inst, 64);
    inst.optimal_hint = 6400;
    for (int32_t r = 0; r < 8; ++r) {
        for (int32_t c = 0; c < 8; ++c) {
            int32_t idx = r * 8 + c;
            inst.x[idx] = static_cast<float>(c * 100);
            inst.y[idx] = static_cast<float>(r * 100);
        }
    }
    build_candidate_graph(inst);
}

void build_clustered_instance(TSPInstance &inst, int32_t n, int32_t clusters, uint64_t seed) {
    alloc_coords(inst, n);
    uint64_t rng = seed;
    float cx[16];
    float cy[16];
    for (int32_t k = 0; k < clusters; ++k) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        cx[k] = 1000.0f + static_cast<float>(r1 % 8000u);
        cy[k] = 1000.0f + static_cast<float>(r2 % 8000u);
    }
    for (int32_t i = 0; i < n; ++i) {
        int32_t cl = i % clusters;
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        float dx = static_cast<float>(static_cast<int32_t>(r1 % 1100u) - 550);
        float dy = static_cast<float>(static_cast<int32_t>(r2 % 1100u) - 550);
        inst.x[i] = cx[cl] + dx;
        inst.y[i] = cy[cl] + dy;
    }
    build_candidate_graph(inst);
}

void build_uniform_instance(TSPInstance &inst, int32_t n, uint64_t seed) {
    alloc_coords(inst, n);
    uint64_t rng = seed;
    for (int32_t i = 0; i < n; ++i) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        inst.x[i] = static_cast<float>(r1 % 10000u);
        inst.y[i] = static_cast<float>(r2 % 10000u);
    }
    build_candidate_graph(inst);
}

void build_ring_hubs_instance(TSPInstance &inst, int32_t n, uint64_t seed) {
    alloc_coords(inst, n);
    uint64_t rng = seed;
    const float two_pi = 6.28318530718f;
    for (int32_t i = 0; i < n; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        float jitter = static_cast<float>(static_cast<int32_t>(r % 240u) - 120);
        float angle = two_pi * static_cast<float>(i) / static_cast<float>(n);
        float radius = (i % 3 == 0) ? 1800.0f : 4200.0f;
        inst.x[i] = 5000.0f + (radius + jitter) * cosf(angle);
        inst.y[i] = 5000.0f + (radius + jitter) * sinf(angle);
    }
    build_candidate_graph(inst);
}

} // namespace tsp
