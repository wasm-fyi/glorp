#pragma once

#include "scene.hpp"

namespace mlt {

struct MLTStats {
    float bootstrap_b;
    uint64_t total_mutations;
    uint64_t large_steps;
    uint64_t small_steps;
    uint64_t accepted_large;
    uint64_t accepted_small;
    uint64_t total_bounces;
    uint64_t keyhole_transits;
    uint64_t caustic_paths;
};

struct RenderResult {
    uint8_t* rgba;
    uint32_t width;
    uint32_t height;
    MLTStats stats;
};

RenderResult run_pssmlt(const Scene& scene, uint32_t width, uint32_t height);

} // namespace mlt
