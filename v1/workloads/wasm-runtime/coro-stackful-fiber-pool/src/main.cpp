#include "glorp_shim.h"
#include "scheduler.hpp"
#include "tasks.hpp"

using namespace coro;

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    Scheduler *sched = static_cast<Scheduler *>(glorp_malloc(sizeof(Scheduler)));
    if (!sched) return 0xDEAD0001ULL;
    sched->init();

    // Prepare 4 deterministic arrays for cooperative shadow-stack quicksort fibers
    static constexpr uint32_t SORT_LEN = 128;
    SortContext sort_ctxs[4];
    uint64_t seed = 0xCAFEBABE12345678ULL;
    for (uint32_t k = 0; k < 4; ++k) {
        int32_t *buf = static_cast<int32_t *>(glorp_malloc(SORT_LEN * sizeof(int32_t)));
        if (!buf) return 0xDEAD0002ULL;
        for (uint32_t i = 0; i < SORT_LEN; ++i) {
            uint64_t r = glorp_splitmix64(&seed);
            buf[i] = static_cast<int32_t>(static_cast<uint32_t>(r) ^ (i * 2654435761u));
        }
        sort_ctxs[k].data = buf;
        sort_ctxs[k].len = SORT_LEN;
    }

    spawn_workload_fibers(*sched, sort_ctxs);
    if (sched->fiber_count != MAX_FIBERS) return 0xDEAD0003ULL;

    if (!sched->run_until_done(200000u)) {
        return 0xDEAD0004ULL;
    }

    // Verify all 16 fibers completed cleanly and sorted arrays are strictly ordered
    uint64_t h = glorp_fnv1a64_init();
    for (uint32_t k = 0; k < 4; ++k) {
        const int32_t *arr = sort_ctxs[k].data;
        for (uint32_t i = 1; i < SORT_LEN; ++i) {
            if (arr[i - 1] > arr[i]) return 0xDEAD0005ULL;
        }
        for (uint32_t i = 0; i < SORT_LEN; i += 4) {
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint32_t>(arr[i])));
        }
    }

    for (uint32_t i = 0; i < MAX_FIBERS; ++i) {
        const Fiber &f = sched->fibers[i];
        if (f.state != FiberState::DONE) return 0xDEAD0006ULL;
        h = glorp_fnv1a64_u64(h, f.checksum);
        h = glorp_fnv1a64_u64(h, f.result);
        h = glorp_fnv1a64_u64(h, f.stack.high_water);
        h = glorp_fnv1a64_u64(h, f.stack.frames_pushed);
        h = glorp_fnv1a64_u64(h, f.yields);
        h = glorp_fnv1a64_u64(h, f.resumes);
    }

    h = glorp_fnv1a64_u64(h, sched->context_switches);
    h = glorp_fnv1a64_u64(h, sched->global_ticks);
    return h;
}
