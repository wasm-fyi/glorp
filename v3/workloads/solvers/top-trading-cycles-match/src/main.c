#include "ttc.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    ttc_mem_reset();

    uint64_t h = 0x77C0123456789ABULL;

    static const int32_t housing_sizes[] = { 32, 48, 64, 96, 128, 160, 192 };
    for (size_t s = 0; s < sizeof(housing_sizes) / sizeof(housing_sizes[0]); s++) {
        ttc_housing_result_t hres;
        ttc_solve_housing(housing_sizes[s], 0x1111222233334444ULL + (uint64_t)s * 0x9E3779B97F4A7C15ULL, &hres);
        uint64_t meta[4] = {
            (uint64_t)hres.n_agents,
            (uint64_t)hres.rounds,
            (uint64_t)hres.cycles_peeled,
            hres.total_rank_sum
        };
        h = XXH64(meta, sizeof(meta), h);
        h = XXH64(hres.match, (size_t)hres.n_agents * sizeof(int32_t), h);
        uint64_t mem_sig = ttc_mem_digest((uint32_t)(hres.n_agents * 64));
        h = XXH64(&mem_sig, sizeof(mem_sig), h);
    }

    static const int32_t kidney_pairs[] = { 48, 72, 96, 128, 144 };
    static const int32_t kidney_alt[]   = { 4,  6,  8,  10,  12 };
    for (size_t s = 0; s < sizeof(kidney_pairs) / sizeof(kidney_pairs[0]); s++) {
        ttc_kidney_result_t kres;
        ttc_solve_kidney(kidney_pairs[s], kidney_alt[s],
                         0xCAFEBABE00000001ULL + (uint64_t)s * 0xD1B54A32D192ED03ULL, &kres);
        uint64_t meta[4] = {
            (uint64_t)kres.matched_count,
            (uint64_t)kres.cycles_peeled,
            (uint64_t)kres.chains_peeled,
            kres.total_score
        };
        h = XXH64(meta, sizeof(meta), h);
        h = XXH64(kres.match, (size_t)kres.n_pairs * sizeof(int32_t), h);
    }

    uint64_t final_slab = ttc_mem_digest(65536u);
    return XXH64(&final_slab, sizeof(final_slab), h);
}
