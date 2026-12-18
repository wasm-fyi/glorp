#include "glorp_shim.h"
#include "lru_k.h"
#include <stdlib.h>

#define TRACE_LEN 6400u

uint64_t benchmark(void) {
    glorp_heap_reset();

    LruKPool pool;
    if (!lruk_init(&pool)) return 0xDEAD0001ULL;

    uint32_t *trace = (uint32_t *)malloc(TRACE_LEN * sizeof(uint32_t));
    if (!trace) return 0xDEAD0002ULL;

    uint64_t rng = 0x4C52554B5F323032ULL;
    /* Build workload trace: hot OLTP working set [0..31] interleaved with 1-shot sequential scans [64..511] */
    for (uint32_t i = 0; i < TRACE_LEN; i++) {
        uint32_t phase = i % 320u;
        if (phase >= 180u && phase < 280u) {
            /* Sequential table scan across 100 cold pages */
            uint32_t scan_base = 64u + ((i / 320u) * 29u) % 340u;
            trace[i] = scan_base + (phase - 180u);
        } else {
            /* Correlated OLTP bursts on hot pages [0..31] */
            uint64_t z = glorp_splitmix64(&rng);
            if ((i & 3u) != 0u && i > 0u && trace[i - 1u] < 32u) {
                trace[i] = trace[i - 1u]; /* correlated repeat */
            } else {
                trace[i] = (uint32_t)(z % 32u);
            }
        }
    }

    /* Pin 2 metadata pages for first half */
    if (!lruk_access(&pool, 0u, false, 0u, true)) return 0xDEAD0003ULL;
    if (!lruk_access(&pool, 1u, false, 0u, true)) return 0xDEAD0004ULL;

    for (uint32_t i = 0; i < TRACE_LEN; i++) {
        uint64_t z = glorp_splitmix64(&rng);
        bool write_op = (trace[i] < 32u) && ((z & 7u) == 0u);
        if (!lruk_access(&pool, trace[i], write_op, (uint8_t)(z & 0xFFu), false)) {
            return 0xDEAD0005ULL;
        }
        if (i == TRACE_LEN / 2u) {
            if (!lruk_unpin(&pool, 0u, false) || !lruk_unpin(&pool, 1u, true)) {
                return 0xDEAD0006ULL;
            }
        }
    }

    if (!lruk_flush_all(&pool)) return 0xDEAD0007ULL;
    uint64_t disk_hash = lruk_verify_disk(&pool);
    if (disk_hash == 0) return 0xDEAD0008ULL;

    uint64_t plain_hot_hits = simulate_plain_lru_hits(trace, TRACE_LEN, 32u);
    /* LRU-2 must preserve hot OLTP set much better than plain LRU during sequential scans */
    if (pool.hot_hits <= plain_hot_hits) {
        return 0xDEAD0009ULL;
    }

    uint64_t h = disk_hash;
    h = glorp_fnv1a64_u64(h, pool.hits);
    h = glorp_fnv1a64_u64(h, pool.misses);
    h = glorp_fnv1a64_u64(h, pool.evictions);
    h = glorp_fnv1a64_u64(h, pool.flushes);
    h = glorp_fnv1a64_u64(h, pool.hot_hits);
    h = glorp_fnv1a64_u64(h, plain_hot_hits);

    free(trace);
    lruk_destroy(&pool);
    return h;
}
