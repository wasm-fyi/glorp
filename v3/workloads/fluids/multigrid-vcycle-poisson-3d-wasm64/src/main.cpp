#include "mg3d.hpp"
#include "glorp_shim.h"
#include <stdint.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    mg3d::MultigridPoisson3D solver;
    if (!solver.init()) {
        return 0xDEAD0001ULL;
    }

    uint64_t total_hash = glorp_fnv1a64_init();

    for (int cid = 0; cid < 2; ++cid) {
        solver.setup_vortex_rhs(cid);
        float r0 = solver.residual_l2(0);
        for (int vc = 0; vc < 6; ++vc) {
            solver.vcycle(0, 3, 3);
        }
        float r_end = solver.residual_l2(0);
        if (r_end >= r0 * 0.01f) {
            return 0xDEAD0002ULL + static_cast<uint64_t>(cid);
        }
        total_hash = glorp_fnv1a64_u64(total_hash, solver.hash_solution());
        total_hash = glorp_fnv1a64_u64(total_hash, static_cast<uint64_t>(static_cast<int32_t>(r_end * 1000.0f)));
    }

    return total_hash;
}
