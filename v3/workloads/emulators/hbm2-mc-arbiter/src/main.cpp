#include "hbm2.hpp"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    auto *trace = static_cast<hbm2::MemReq *>(glorp_calloc(hbm2::TRACE_LEN, sizeof(hbm2::MemReq)));
    auto *mc    = static_cast<hbm2::Controller *>(glorp_calloc(1, sizeof(hbm2::Controller)));

    hbm2::init_controller(*mc);
    hbm2::generate_trace(trace, hbm2::TRACE_LEN);
    hbm2::run_simulation(*mc, trace, hbm2::TRACE_LEN);

    uint64_t total_reads = 0, total_writes = 0, total_hits = 0, total_conf = 0, total_turns = 0;
    for (uint32_t c = 0; c < hbm2::NUM_CHANNELS; c++) {
        total_reads  += mc->ch[c].reads_served;
        total_writes += mc->ch[c].writes_served;
        total_hits   += mc->ch[c].row_hits;
        total_conf   += mc->ch[c].row_conflicts;
        total_turns  += mc->ch[c].turnarounds;
    }

    if (total_reads + total_writes != hbm2::TRACE_LEN ||
        total_hits == 0 ||
        total_conf == 0 ||
        total_turns < 8 ||
        mc->relaxed_simd_probes < 1000 ||
        mc->tail_dispatches < 1000)
    {
        __builtin_trap();
    }

    XXH64_state_t h;
    XXH64_reset(&h, 0x243F6A8885A308D3ULL);
    for (uint32_t c = 0; c < hbm2::NUM_CHANNELS; c++) {
        const auto &pc = mc->ch[c];
        uint64_t stats[8] = {
            pc.reads_served,
            pc.writes_served,
            pc.row_hits,
            pc.row_misses,
            pc.row_conflicts,
            pc.turnarounds,
            pc.refreshes,
            pc.total_latency
        };
        XXH64_update(&h, stats, sizeof(stats));
    }
    uint64_t tail[3] = { mc->cycle, mc->relaxed_simd_probes, mc->tail_dispatches };
    XXH64_update(&h, tail, sizeof(tail));
    return XXH64_digest(&h);
}
