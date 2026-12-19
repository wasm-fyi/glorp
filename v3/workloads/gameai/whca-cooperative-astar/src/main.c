#include "whca.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    WhcaMap *map = (WhcaMap *)glorp_malloc(sizeof(WhcaMap));
    WhcaContext *ctx = (WhcaContext *)glorp_malloc(sizeof(WhcaContext));
    if (!map || !ctx) return 0;

    XXH64_hash_t digest = 0x5748434132303236ULL;
    uint64_t stats[10];

    for (int32_t s = 0; s < 4; s++) {
        whca_build_map(map, s);
        uint32_t reached = 0;
        uint32_t collisions = 0;
        whca_run_scenario(ctx, map, &reached, &collisions);

        uint64_t rra_exp = 0;
        for (int a = 0; a < NUM_AGENTS; a++) {
            rra_exp += ctx->rra[a].expansions;
        }

        stats[0] = (uint64_t)s;
        stats[1] = (uint64_t)reached;
        stats[2] = (uint64_t)collisions;
        stats[3] = (uint64_t)ctx->total_steps;
        stats[4] = (uint64_t)ctx->blocked_events;
        stats[5] = (uint64_t)ctx->simd_evals;
        stats[6] = rra_exp;
        stats[7] = ctx->st.probes;
        stats[8] = ctx->st.insertions;
        stats[9] = 0;

        digest = XXH64(ctx->cur_x, sizeof(ctx->cur_x), digest);
        digest = XXH64(ctx->cur_y, sizeof(ctx->cur_y), digest);
        digest = XXH64(stats, sizeof(stats), digest);
    }

    return (uint64_t)digest;
}
