#include "vrptw.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

static inline int64_t q1e3(double v) {
    double s = v * 1000.0;
    return (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = 0x7A805EAC40012345ULL;
    for (int32_t kind = 0; kind < 4; kind++) {
        VrpInstance *inst = (VrpInstance *)glorp_malloc(sizeof(VrpInstance));
        VrpSolution *sol = (VrpSolution *)glorp_malloc(sizeof(VrpSolution));
        TabuStats stats;

        build_solomon_instance(kind, 0xCAFE000100020003ULL + (uint64_t)kind * 0x9E3779B97F4A7C15ULL, inst);
        solve_vrptw_reactive_tabu(inst, 45, 0xD1B54A32D192ED03ULL ^ (uint64_t)kind, sol, &stats);

        if (!verify_vrp_solution(inst, sol)) __builtin_trap();
        /* Trigger Wasm 3.0 exception-handling check on an intentionally tight probe + valid routes */
        double eh_probe = vrp_eh_check_stop(inst->capacity + 1, inst->capacity, 0.0, 100.0, 1);
        if (eh_probe >= 0.0) __builtin_trap();

        int64_t rec[6] = {
            (int64_t)stats.initial_vehicles,
            (int64_t)stats.final_vehicles,
            q1e3(stats.final_distance),
            (int64_t)stats.moves_applied,
            (int64_t)stats.diversifications,
            (int64_t)hash_vrp_solution(sol)
        };
        h = XXH64(rec, sizeof(rec), h);
    }
    return h;
}
