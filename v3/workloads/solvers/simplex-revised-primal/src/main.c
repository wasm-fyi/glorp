#include "lp.h"
#include "xxhash.h"
#include <string.h>

typedef struct {
    int64_t obj_micro;
    int32_t status;
    int32_t total_iters;
    int32_t refactor_count;
    int32_t ft_updates;
    int32_t bound_flips;
    int32_t harris_picks;
    uint32_t basis_crc;
    uint32_t resid_ok;
} InstanceDigest;

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    InstanceDigest digests[NUM_NETLIB_INSTANCES];
    memset(digests, 0, sizeof(digests));

    for (int idx = 0; idx < NUM_NETLIB_INSTANCES; idx++) {
        LpModel orig_lp, scaled_lp;
        build_netlib_instance(idx, &orig_lp, &scaled_lp);

        SimplexSolver solver;
        simplex_init(&solver, &scaled_lp, 4000);
        LpStatus st = simplex_solve(&solver);
        simplex_compute_residuals(&solver, &orig_lp);

        /* Verify optimal status, primal/dual feasibility, and strong duality! */
        int resid_ok = (st == LP_STATUS_OPTIMAL &&
                        solver.primal_resid < 1e-4 &&
                        solver.dual_resid < 1e-4 &&
                        solver.duality_gap < 1e-3);
        if (!resid_ok) {
            __builtin_trap();
        }

        /* Hash sorted/ordered basis variable IDs and rounded primal values */
        uint64_t bhash = XXH64(solver.basis, (size_t)orig_lp.m * sizeof(int), 0x9E3779B97F4A7C15ULL + (uint64_t)idx);

        /* Quantize optimal objective to 1e-4 precision for cross-engine determinism */
        double scaled_obj = solver.optimal_obj * 1e4;
        int64_t q_obj = (int64_t)(scaled_obj >= 0.0 ? floor(scaled_obj + 0.5) : ceil(scaled_obj - 0.5));

        digests[idx].obj_micro = q_obj;
        digests[idx].status = (int32_t)st;
        digests[idx].total_iters = (int32_t)solver.iter;
        digests[idx].refactor_count = (int32_t)solver.lu.refactor_count;
        digests[idx].ft_updates = (int32_t)solver.lu.ft_update_count;
        digests[idx].bound_flips = (int32_t)solver.bound_flips;
        digests[idx].harris_picks = (int32_t)solver.harris_picks;
        digests[idx].basis_crc = (uint32_t)(bhash ^ (bhash >> 32));
        digests[idx].resid_ok = (uint32_t)resid_ok;
    }

    return XXH64(digests, sizeof(digests), 0x51A91E50DE7E5123ULL);
}
