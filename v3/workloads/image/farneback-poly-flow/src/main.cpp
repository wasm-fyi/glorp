#include "farneback.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdlib.h>

static uint64_t hash_flow_quantized(const FlowField &flow, uint64_t seed) {
    size_t n = (size_t)flow.w * (size_t)flow.h;
    int16_t *q = (int16_t *)malloc(n * 2 * sizeof(int16_t));
    for (size_t i = 0; i < n; i++) {
        float su = flow.u[i] * 64.0f;
        float sv = flow.v[i] * 64.0f;
        if (su > 32000.0f) su = 32000.0f; else if (su < -32000.0f) su = -32000.0f;
        if (sv > 32000.0f) sv = 32000.0f; else if (sv < -32000.0f) sv = -32000.0f;
        q[2 * i]     = (int16_t)(su >= 0.0f ? (su + 0.5f) : (su - 0.5f));
        q[2 * i + 1] = (int16_t)(sv >= 0.0f ? (sv + 0.5f) : (sv - 0.5f));
    }
    uint64_t h = XXH64(q, n * 2 * sizeof(int16_t), seed);
    free(q);
    return h;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t checksum = glorp_fnv1a64_init();
    constexpr int W = 128;
    constexpr int H = 96;

    for (uint32_t s = 0; s < 2; s++) {
        ScenePair sp = generate_flow_scene(W, H, s);
        Pyramid5 p1 = build_pyramid5(sp.img1);
        Pyramid5 p2 = build_pyramid5(sp.img2);

        FlowField flow = alloc_flow(W, H);
        solve_farneback_pyramid(p1, p2, flow);

        FlowStats st = evaluate_flow(flow, sp.gt);
        uint64_t fh = hash_flow_quantized(flow, 0xFA243BAC00ULL + s);
        uint64_t epe_q = (uint64_t)(st.mean_epe * 1000.0f + 0.5f);
        uint64_t mag_q = (uint64_t)(st.mean_mag * 1000.0f + 0.5f);

        checksum = glorp_fnv1a64_u64(checksum, fh);
        checksum = glorp_fnv1a64_u64(checksum, epe_q);
        checksum = glorp_fnv1a64_u64(checksum, mag_q);
        checksum = glorp_fnv1a64_u64(checksum, st.valid_px);

        for (int l = 0; l < Pyramid5::LEVELS; l++) {
            free(p1.lvl[l].data);
            free(p2.lvl[l].data);
        }
        free(sp.img1.data);
        free(sp.img2.data);
        free(sp.gt.u);
        free(sp.gt.v);
        free(flow.u);
        free(flow.v);
    }

    return checksum;
}
