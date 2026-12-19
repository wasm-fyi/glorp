#include "caves.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t *state = XXH64_createState();
    XXH64_reset(state, 0x9E3779B97F4A7C15ULL);

    static const uint32_t wall_pcts[4] = {44u, 46u, 48u, 45u};

    for (int layer = 0; layer < 4; layer++) {
        CaveGrid *g = cave_create(88, 56);
        uint64_t seed = 0xD1B54A32D192ED03ULL ^ ((uint64_t)(layer + 1) * 0x9E3779B97F4A7C15ULL);
        cave_seed(g, seed, wall_pcts[layer]);

        for (int i = 0; i < 4; i++) {
            cave_step_ca(g, 1);
        }
        for (int i = 0; i < 3; i++) {
            cave_step_ca(g, 0);
        }

        int32_t final_regions = cave_connect_pockets_bfs(g);
        if (final_regions != 1 || g->floor_tiles < 500) {
            return 0xDEAD0001ULL;
        }

        uint64_t meta[3] = {
            (uint64_t)g->initial_regions,
            (uint64_t)g->tunnels_carved,
            (uint64_t)g->floor_tiles
        };
        XXH64_update(state, meta, sizeof(meta));
        XXH64_update(state, g->front, (size_t)g->w * (size_t)g->h);
    }

    uint64_t digest = XXH64_digest(state);
    XXH64_freeState(state);
    return digest;
}
