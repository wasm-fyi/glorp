#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "zo_vm.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    zo_init();

    int32_t entries[4];
    zo_build_programs(entries);

    uint64_t results[8];

    /* 1. Non-tail continuation marks across 28 frames */
    int64_t a0[2] = { 28, 0 };
    results[0] = (uint64_t)zo_run_chunk(entries[0], a0, 2);

    /* 2. Tail-recursive continuation marks across 200 iterations (single frame overwrite) */
    int64_t a1[2] = { 200, 1 };
    results[1] = (uint64_t)zo_run_chunk(entries[1], a1, 2);

    /* 3. Nested delimited prompts (tag 10 / tag 20) & exception-tag aborts */
    int64_t a2[1] = { 45 };
    results[2] = (uint64_t)zo_run_chunk(entries[2], a2, 1);

    /* 4. Fold VM & WasmGC/exceptions telemetry */
    results[3] = zo_get_ops_count();
    results[4] = zo_get_tail_calls_count();
    results[5] = (uint64_t)rk_stat_writes();
    results[6] = (uint64_t)rk_stat_overwrites();
    results[7] = (uint64_t)rk_stat_aborts();

    return XXH64(results, sizeof(results), 0x5241434B45545A4FULL);
}
