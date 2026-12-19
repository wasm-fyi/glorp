#include "wfc.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    WfcRuleset *rules = (WfcRuleset *)glorp_malloc(sizeof(WfcRuleset));
    WfcGrid *grid = (WfcGrid *)glorp_malloc(sizeof(WfcGrid));
    if (!rules || !grid) return 0;

    if (wfc_load_catalog_json(rules) <= 0) return 0;
    wfc_build_states_and_compat(rules);

    XXH64_hash_t digest = 0x5746433344303031ULL;
    uint64_t summary[12];

    for (int32_t biome = 0; biome < 4; biome++) {
        uint64_t seed = 0x9E3779B97F4A7C15ULL ^ ((uint64_t)(biome + 1) * 0xBF58476D1CE4E5B9ULL);
        wfc_grid_init(grid, rules, seed, biome);
        int32_t status = wfc_solve(grid, WFC_CELLS * 2);

        uint32_t solid = 0;
        uint32_t structural = 0;
        uint32_t valid_edges = wfc_validate_and_stats(grid, &solid, &structural);

        digest = XXH64(grid->collapsed, WFC_CELLS, digest);

        summary[0] = (uint64_t)(uint32_t)status;
        summary[1] = (uint64_t)rules->num_states;
        summary[2] = (uint64_t)valid_edges;
        summary[3] = (uint64_t)solid;
        summary[4] = (uint64_t)structural;
        summary[5] = (uint64_t)grid->contradictions;
        summary[6] = (uint64_t)grid->backtracks;
        summary[7] = (uint64_t)grid->propagations;
        summary[8] = (uint64_t)(uint32_t)grid->last_exn_info;
        summary[9] = grid->rng;
        digest = XXH64(summary, sizeof(uint64_t) * 10, digest);
    }

    return (uint64_t)digest;
}
