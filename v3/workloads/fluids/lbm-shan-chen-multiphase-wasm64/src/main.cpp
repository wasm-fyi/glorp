#include "shan_chen.hpp"
#include "glorp_shim.h"
#include <stdint.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    shanchen::ShanChenLBM sim;
    if (!sim.init()) {
        return 0xDEAD0001ULL;
    }

    // Run 80 multiphase Shan-Chen timesteps (nucleation, bubble detachment, coalescence)
    sim.step(80);
    shanchen::SimStats st = sim.compute_stats();

    // Sanity check physical phase separation & conservation
    if (st.liquid_cells < 200 || st.vapor_cells < 200) {
        return 0xDEAD0002ULL;
    }
    if (st.max_rho < 1.5f || st.min_rho > 0.5f) {
        return 0xDEAD0003ULL;
    }

    uint64_t h = st.field_hash;
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int32_t>(st.total_mass * 100.0f)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int32_t>(st.kinetic_energy * 100000.0f)));
    return h;
}
