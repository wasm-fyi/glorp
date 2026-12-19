#pragma once
#include <stdint.h>
#include "fiber.hpp"
#include "channel.hpp"

namespace coro {

class Scheduler {
public:
    Fiber fibers[MAX_FIBERS];
    Channel channels[MAX_CHANNELS];
    Barrier barrier;

    uint16_t ready_q[MAX_FIBERS * 2];
    uint32_t rq_head;
    uint32_t rq_tail;
    uint32_t rq_count;

    uint32_t fiber_count;
    uint32_t active_fibers;
    uint32_t context_switches;
    uint32_t canary_failures;
    uint64_t global_ticks;

    void init();
    int32_t spawn(uint8_t priority, FrameStepFn entry_fn, uint32_t frame_bytes, void *arg);
    void enqueue_ready(uint16_t fid);
    int32_t dequeue_ready();

    YieldAction send_packet(Fiber *f, uint32_t chan_id, const Packet &pkt);
    YieldAction recv_packet(Fiber *f, uint32_t chan_id, Packet *out);
    YieldAction wait_barrier(Fiber *f, uint32_t *seen_gen);
    YieldAction join_fiber(Fiber *f, uint16_t target_id);

    bool run_until_done(uint32_t max_switches);
};

} // namespace coro
