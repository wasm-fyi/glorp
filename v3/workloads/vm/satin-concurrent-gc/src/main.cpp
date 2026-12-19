#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "satb_collector.hpp"

static SatinCollector g_gc;

static uint64_t xorshift64(uint64_t *s) {
    uint64_t x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    return x;
}

static int32_t build_subgraph(uint64_t *rng, int32_t depth, int32_t tag) {
    int32_t id = g_gc.alloc_node(xorshift64(rng) ^ static_cast<uint64_t>(tag));
    if (id <= 0 || depth <= 0) return id;
    int32_t left = build_subgraph(rng, depth - 1, tag * 3 + 1);
    int32_t right = build_subgraph(rng, depth - 1, tag * 3 + 2);
    g_gc.write_field(id, 0, left);
    g_gc.write_field(id, 1, right);
    return id;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    g_gc.reset();

    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    uint64_t epoch_sigs[12];

    /* Build persistent root trees in slots 0..7 */
    for (int32_t r = 0; r < 8; r++) {
        g_gc.set_root(r, build_subgraph(&rng, 4, r + 1)); /* 31 nodes each = 248 live */
    }

    /* Run 12 concurrent SATB GC epochs interleaved with mutator allocations & edge rewrites */
    for (int32_t epoch = 0; epoch < 12; epoch++) {
        g_gc.begin_mark_cycle();

        for (int32_t step = 0; step < 24; step++) {
            /* Mutator allocates transient garbage & rewires existing live nodes while marking! */
            int32_t transient = build_subgraph(&rng, 3, epoch * 100 + step);
            g_gc.set_root(16 + (step & 3), transient);

            /* Rewrite edge on a persistent root -> triggers Yuasa SATB write barrier! */
            int32_t target_root = g_gc.get_root((step + epoch) & 7);
            if (target_root > 0) {
                int32_t old_left = g_gc.read_field(target_root, 0);
                int32_t old_right = g_gc.read_field(target_root, 1);
                /* Move old_left to slot 2, replace slot 0 with fresh child, drop old_right */
                g_gc.write_field(target_root, 2, old_left);
                int32_t leaf = g_gc.alloc_node(xorshift64(&rng));
                g_gc.write_field(target_root, 0, leaf);
                if (old_right > 0 && (step & 1) == 0) {
                    int32_t grand = g_gc.read_field(old_right, 0);
                    g_gc.write_field(target_root, 3, grand);
                }
            }

            /* Bounded-work incremental SATB mark slice (never stop-the-world!) */
            g_gc.incremental_mark_step(16);

            /* Drop transient root so garbage becomes reclaimable next cycle */
            if ((step & 3) == 3) {
                g_gc.set_root(16 + (step & 3), 0);
            }
        }

        /* Clear remaining transient roots and finish epoch sweep */
        for (int32_t t = 16; t < 20; t++) {
            g_gc.set_root(t, 0);
        }
        g_gc.finish_and_sweep();
        epoch_sigs[epoch] = g_gc.verify_live_graph();
    }

    uint64_t summary[8];
    summary[0] = XXH64(epoch_sigs, sizeof(epoch_sigs), 0x534154494EULL);
    summary[1] = g_gc.total_allocs();
    summary[2] = g_gc.total_reclaimed();
    summary[3] = g_gc.total_slices();
    summary[4] = g_gc.total_cycles();
    summary[5] = g_gc.barrier_checksum();
    summary[6] = static_cast<uint64_t>(satb_stat_barriers());
    summary[7] = static_cast<uint64_t>(satb_stat_marked());

    return XXH64(summary, sizeof(summary), 0x4743534154423330ULL);
}
