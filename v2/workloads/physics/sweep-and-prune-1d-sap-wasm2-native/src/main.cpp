#include "glorp_shim.h"
#include "sap.hpp"

struct BodyVel {
    float v[3];
};

static SweepAndPrune1D g_sap;
static BodyVel g_vel[SAP_MAX_BODIES];

static uint64_t brute_force_3d_hash(const SweepAndPrune1D& sap, uint32_t& out_count) {
    uint64_t h = glorp_fnv1a64_init();
    out_count = 0;
    for (uint32_t a = 0; a < sap.count; a++) {
        const AABB& ba = sap.boxes[a];
        for (uint32_t b = a + 1; b < sap.count; b++) {
            const AABB& bb = sap.boxes[b];
            if (ba.min[0] <= bb.max[0] && bb.min[0] <= ba.max[0] &&
                ba.min[1] <= bb.max[1] && bb.min[1] <= ba.max[1] &&
                ba.min[2] <= bb.max[2] && bb.min[2] <= ba.max[2]) {
                out_count++;
                h = glorp_fnv1a64_u64(h, ((uint64_t)a << 16) | b);
            }
        }
    }
    return h;
}

static bool verify_kats(uint64_t& h) {
    g_sap.init(24);
    uint64_t rng = 0x1122334455667788ULL;

    // Seed boxes including deliberate touching and overlapping cases
    for (uint32_t i = 0; i < 24; i++) {
        float cx = (float)((int)(glorp_splitmix64(&rng) % 200) - 100) * 0.05f;
        float cy = (float)((int)(glorp_splitmix64(&rng) % 200) - 100) * 0.05f;
        float cz = (float)((int)(glorp_splitmix64(&rng) % 200) - 100) * 0.05f;
        float hx = 0.6f + (float)(i % 4) * 0.25f;
        float hy = 0.6f + (float)((i + 1) % 4) * 0.2f;
        float hz = 0.6f + (float)((i + 2) % 4) * 0.2f;
        g_sap.boxes[i] = {{cx - hx, cy - hy, cz - hz}, {cx + hx, cy + hy, cz + hz}};
        g_vel[i] = {{
            (float)((int)(glorp_splitmix64(&rng) % 40) - 20) * 0.02f,
            (float)((int)(glorp_splitmix64(&rng) % 40) - 20) * 0.02f,
            (float)((int)(glorp_splitmix64(&rng) % 40) - 20) * 0.02f
        }};
    }
    // Exact boundary-touching pair: [0, 1] and [1, 2]
    g_sap.boxes[0] = {{0.0f, 0.0f, 0.0f}, {1.0f, 1.0f, 1.0f}};
    g_sap.boxes[1] = {{1.0f, 0.5f, 0.5f}, {2.0f, 1.5f, 1.5f}};
    g_sap.build_initial();

    for (uint32_t step = 0; step < 12; step++) {
        for (uint32_t i = 0; i < 24; i++) {
            for (int k = 0; k < 3; k++) {
                g_sap.boxes[i].min[k] += g_vel[i].v[k];
                g_sap.boxes[i].max[k] += g_vel[i].v[k];
            }
        }
        SapStats st = g_sap.update_and_query();
        uint32_t bf_count = 0;
        uint64_t bf_hash = brute_force_3d_hash(g_sap, bf_count);
        if (st.pairs_3d != bf_count || st.pair_hash != bf_hash) {
            return false;
        }
        h = glorp_fnv1a64_u64(h, st.pair_hash ^ ((uint64_t)st.swaps << 32));
    }
    return true;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();
    if (!verify_kats(h)) {
        return 0xDEAD0001ULL;
    }

    const uint32_t N = 192;
    g_sap.init(N);
    uint64_t rng = 0xa5a55a5a12349876ULL;
    const float bound = 18.0f;

    for (uint32_t i = 0; i < N; i++) {
        float cx = ((float)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0f - 0.5f) * 2.0f * (bound - 1.5f);
        float cy = ((float)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0f - 0.5f) * 2.0f * (bound - 1.5f);
        float cz = ((float)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0f - 0.5f) * 2.0f * (bound - 1.5f);
        float hx = 0.5f + ((float)(glorp_splitmix64(&rng) & 0xFF) / 256.0f) * 1.1f;
        float hy = 0.5f + ((float)(glorp_splitmix64(&rng) & 0xFF) / 256.0f) * 1.1f;
        float hz = 0.5f + ((float)(glorp_splitmix64(&rng) & 0xFF) / 256.0f) * 1.1f;
        g_sap.boxes[i] = {{cx - hx, cy - hy, cz - hz}, {cx + hx, cy + hy, cz + hz}};

        for (int k = 0; k < 3; k++) {
            float s = ((float)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0f - 0.5f) * 0.45f;
            g_vel[i].v[k] = s;
        }
    }
    g_sap.build_initial();

    for (uint32_t frame = 0; frame < 80; frame++) {
        for (uint32_t i = 0; i < N; i++) {
            for (int k = 0; k < 3; k++) {
                float d = g_vel[i].v[k];
                g_sap.boxes[i].min[k] += d;
                g_sap.boxes[i].max[k] += d;
                if (g_sap.boxes[i].min[k] < -bound || g_sap.boxes[i].max[k] > bound) {
                    g_vel[i].v[k] = -d;
                }
            }
        }
        SapStats st = g_sap.update_and_query();
        h = glorp_fnv1a64_u64(h, st.pair_hash);
        h = glorp_fnv1a64_u64(h, ((uint64_t)st.swaps << 32) | ((uint64_t)st.x_candidates << 16) | st.pairs_3d);
    }

    return h;
}
