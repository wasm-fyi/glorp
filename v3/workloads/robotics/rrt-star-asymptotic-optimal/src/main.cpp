#include "rrt_star.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    rrtstar::Env4D env;
    rrtstar::init_warehouse_env(env);

    uint64_t h = 0x4604ULL;
    const rrtstar::State4 starts[2] = {
        {{0.8f, 1.2f, 1.0f, 0.0f}},
        {{0.9f, 8.8f, 1.2f, -0.5f}}
    };
    const rrtstar::State4 goals[2] = {
        {{9.1f, 8.5f, 2.1f, 1.2f}},
        {{9.0f, 1.5f, 1.4f, 0.8f}}
    };

    for (int run = 0; run < 2; run++) {
        gc_rrtstar_reset();
        rrtstar::RrtStarSummary s = rrtstar::run_rrt_star(
            env, starts[run], goals[run], 750, 0x46040000ULL + (uint64_t)run * 3571ULL);
        uint64_t rec[6] = {
            (uint64_t)s.goal_reached,
            (uint64_t)s.total_nodes,
            (uint64_t)s.rewire_count,
            (uint64_t)(s.cost_mid * 1000.0f),
            (uint64_t)(s.cost_final * 1000.0f),
            s.gc_digest
        };
        h = XXH64(rec, sizeof(rec), h);
    }
    return h;
}
