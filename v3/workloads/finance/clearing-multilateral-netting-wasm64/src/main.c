#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "clearing.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    ClearingEngine *eng = (ClearingEngine *)glorp_malloc(sizeof(ClearingEngine));
    uint64_t acc = 0x9E3779B97F4A7C15ULL;

    for (int scenario = 0; scenario < 6; scenario++) {
        clearing_init(eng);
        uint64_t rng = 0xA5A55A5AF00DF00DULL ^ ((uint64_t)scenario * 0x100000001B3ULL);

        for (uint16_t b = 0; b < CL_NUM_BANKS; b++) {
            uint64_t r = glorp_splitmix64(&rng);
            /* Tight intraday liquidity to induce realistic gridlock */
            eng->balance[b] = (int64_t)(180000 + (r % 420000));
            eng->credit_limit[b] = (int64_t)(120000 + ((r >> 16) % 240000));
        }

        /* Inject deliberate bilateral deadlocks and 3/4/5-bank multilateral cycles */
        for (uint16_t c = 0; c < 6; c++) {
            uint16_t b0 = (uint16_t)((c * 4u) % CL_NUM_BANKS);
            uint16_t b1 = (uint16_t)((b0 + 1u) % CL_NUM_BANKS);
            uint16_t b2 = (uint16_t)((b0 + 2u) % CL_NUM_BANKS);
            uint16_t b3 = (uint16_t)((b0 + 3u) % CL_NUM_BANKS);
            int64_t amt = 950000 + (int64_t)c * 75000; /* exceeds individual balance + credit limit */
            clearing_submit(eng, b0, b1, amt, 1, c);
            clearing_submit(eng, b1, b2, amt - 40000, 1, c);
            clearing_submit(eng, b2, b3, amt - 20000, 1, c);
            clearing_submit(eng, b3, b0, amt - 60000, 1, c);
        }

        /* Inject 360 intraday interbank payment orders across 12 settlement ticks */
        for (uint16_t tick = 0; tick < 12; tick++) {
            for (int k = 0; k < 30; k++) {
                uint64_t r = glorp_splitmix64(&rng);
                uint16_t s = (uint16_t)(r % CL_NUM_BANKS);
                uint16_t d = (uint16_t)((s + 1u + ((r >> 8) % (CL_NUM_BANKS - 1u))) % CL_NUM_BANKS);
                int64_t amt = (int64_t)(45000 + ((r >> 16) % 680000));
                uint8_t prio = ((r >> 32) & 7u) == 0u ? 0u : 1u;
                clearing_submit(eng, s, d, amt, prio, tick);
            }
            /* Run periodic LSM resolution every 3 ticks */
            if ((tick % 3u) == 2u) {
                clearing_run_rtgs_pass(eng);
                clearing_run_bilateral_offset(eng);
                clearing_run_cycle_elimination(eng);
                clearing_run_lsm_batch(eng);
                clearing_run_rtgs_pass(eng);
            }
        }

        acc = XXH64(eng->balance, sizeof(eng->balance), acc);
        acc = XXH64(eng->obl, sizeof(eng->obl), acc);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)eng->settled_rtgs);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)eng->settled_bilateral);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)eng->settled_cycle);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)eng->settled_lsm);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)eng->cycles_cleared << 32) | eng->lsm_rounds);
    }

    return acc;
}
