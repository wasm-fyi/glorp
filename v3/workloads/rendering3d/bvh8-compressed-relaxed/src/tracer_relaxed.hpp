#pragma once

#include "cwbvh8.hpp"

namespace bvh8 {

struct Hit {
    float t;
    float u;
    float v;
    uint32_t tri_id;
};

struct TraceTelemetry {
    uint64_t rays_cast;
    uint64_t node_visits;
    uint64_t box8_tests;
    uint64_t tri_packet_tests;
    uint64_t primary_hits;
    uint64_t shadow_hits;
};

struct RenderOutput {
    uint8_t* rgba;
    uint32_t width;
    uint32_t height;
    TraceTelemetry stats;
};

void render_frame_cwbvh8(const Scene& scene, const CWBVH8& bvh,
                         uint32_t width, uint32_t height, RenderOutput* out);

} // namespace bvh8
