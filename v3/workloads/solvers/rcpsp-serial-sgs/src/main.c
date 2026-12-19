#include "rcpsp.h"
#include "glorp_shim.h"
#include "xxhash.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = glorp_fnv1a64_init();
    const uint64_t seeds[4] = {
        0x517cc1b727220a95ULL,
        0x9e3779b97f4a7c15ULL,
        0xbf58476d1ce4e5b9ULL,
        0x94d049bb133111ebULL,
    };

    for (int k = 0; k < 4; ++k) {
        RCPSPInstance inst;
        gen_rcpsp_instance(&inst, k, seeds[k]);
        int cpm_lb = compute_cpm_lower_bound(&inst);

        int pop_size = (k < 2) ? 20 : 16;
        int gens = (k < 2) ? 35 : 28;
        Schedule best = run_bipop_ga(&inst, pop_size, gens, seeds[k] ^ 0xA5A5A5A5ULL);

        if (!verify_schedule(&inst, &best) || best.makespan < cpm_lb) {
            __builtin_trap();
        }

        uint64_t energy = skyline_energy_simd(&inst, &best);
        uint64_t rec[4] = {
            (uint64_t)k,
            (uint64_t)cpm_lb,
            (uint64_t)best.makespan,
            energy,
        };
        acc = XXH64(rec, sizeof(rec), acc);
        acc = XXH64(best.start, (size_t)inst.n_jobs * sizeof(int), acc);
    }

    return acc;
}
