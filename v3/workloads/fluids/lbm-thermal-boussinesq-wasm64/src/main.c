#include "thermal_lbm.h"
#include "glorp_shim.h"
#include <stdint.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    ThermalLBM sim;
    if (!tlbm_init(&sim)) {
        return 0xDEAD0001ULL;
    }

    tlbm_step(&sim, 110);
    ThermalStats st = tlbm_stats(&sim);

    if (st.mean_temp < 0.25f || st.mean_temp > 0.85f) {
        return 0xDEAD0002ULL;
    }
    if (st.kinetic_energy <= 0.0f || st.max_speed > 0.35f) {
        return 0xDEAD0003ULL;
    }

    uint64_t h = st.checksum;
    h = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(st.mean_temp * 100000.0f));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(st.kinetic_energy * 100000.0f));
    return h;
}
