#pragma once
#include <stdint.h>
#include "scheduler.hpp"

namespace coro {

struct SortContext {
    int32_t *data;
    uint32_t len;
};

void spawn_workload_fibers(Scheduler &sched, SortContext *sort_ctxs);

} // namespace coro
