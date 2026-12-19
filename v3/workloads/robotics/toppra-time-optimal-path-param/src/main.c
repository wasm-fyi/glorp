#include "toppra.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    ToppraProblem *prob = (ToppraProblem *)glorp_malloc(sizeof(ToppraProblem));
    uint64_t h = 0x4608ULL;

    for (int path_id = 0; path_id < 2; path_id++) {
        topp_mem_reset();
        toppra_build_path_and_dynamics(prob, path_id);
        bool ok = toppra_solve_reachability(prob);
        uint64_t mm_digest = topp_mem_profile_digest(TOPP_GRID + 1);

        uint64_t rec[4] = {
            (uint64_t)ok,
            (uint64_t)(prob->total_time * 100000.0),
            (uint64_t)(prob->peak_vel * 100000.0),
            mm_digest
        };
        h = XXH64(rec, sizeof(rec), h);
        h = XXH64(prob->x_opt, sizeof(prob->x_opt), h);
    }

    glorp_free(prob);
    return h;
}
