#include "soil_types.hpp"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static inline int32_t q_i32(float v) {
    if (v > 2e9f) return 2000000000;
    if (v < -2e9f) return -2000000000;
    return (int32_t)(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    richards_v3_reset();

    SoilGrid g;
    soil_init_domain(g);

    float init_water = soil_total_moisture(g);

    // 14 steps: intense storm pulse followed by drainage and root uptake
    for (int32_t step = 0; step < 14; step++) {
        float flux = (step < 8) ? 0.085f : 0.004f;
        soil_step_infiltration(g, 0.08f, flux);
    }

    float final_water = soil_total_moisture(g);

    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x5249434841524453ULL);

    int32_t *qbuf = (int32_t *)glorp_malloc((size_t)R_TOTAL * 2 * sizeof(int32_t));
    for (int32_t i = 0; i < R_TOTAL; i++) {
        qbuf[2 * i]     = q_i32(g.psi[i] * 4096.0f);
        qbuf[2 * i + 1] = q_i32(g.theta_k[i] * 65536.0f);
    }
    XXH64_update(st, qbuf, (size_t)R_TOTAL * 2 * sizeof(int32_t));

    uint32_t stats[5] = {
        g.total_picard_iters,
        g.total_cg_iters,
        g.cutbacks,
        (uint32_t)q_i32((final_water - init_water) * 100000.0f),
        (uint32_t)q_i32(g.cumulative_infil * 100000.0f)
    };
    XXH64_update(st, stats, sizeof(stats));

    return XXH64_digest(st) ^ richards_v3_digest();
}
