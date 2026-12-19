#include "scheduler.hpp"

namespace coro {

void Scheduler::init() {
    fiber_count = 0;
    active_fibers = 0;
    context_switches = 0;
    canary_failures = 0;
    global_ticks = 0;
    rq_head = 0;
    rq_tail = 0;
    rq_count = 0;
    for (uint32_t i = 0; i < MAX_CHANNELS; ++i) {
        channels[i].init();
    }
    barrier.init(1);
}

void Scheduler::enqueue_ready(uint16_t fid) {
    if (rq_count >= MAX_FIBERS * 2) return;
    // Priority insertion for high-priority fibers (priority 0 is highest)
    uint8_t prio = fibers[fid].priority;
    if (prio == 0 && rq_count > 0) {
        rq_head = (rq_head == 0) ? (MAX_FIBERS * 2 - 1u) : (rq_head - 1u);
        ready_q[rq_head] = fid;
    } else {
        ready_q[rq_tail] = fid;
        rq_tail = (rq_tail + 1u) % (MAX_FIBERS * 2);
    }
    rq_count += 1;
}

int32_t Scheduler::dequeue_ready() {
    if (rq_count == 0) return -1;
    uint16_t fid = ready_q[rq_head];
    rq_head = (rq_head + 1u) % (MAX_FIBERS * 2);
    rq_count -= 1;
    return static_cast<int32_t>(fid);
}

int32_t Scheduler::spawn(uint8_t priority, FrameStepFn entry_fn, uint32_t frame_bytes, void *arg) {
    if (fiber_count >= MAX_FIBERS) return -1;
    uint32_t id = fiber_count++;
    Fiber &f = fibers[id];
    f.id = id;
    f.priority = priority;
    f.state = FiberState::READY;
    f.wait_target = 0;
    f.result = 0;
    f.checksum = 14695981039346656037ULL ^ (static_cast<uint64_t>(id) * 0x9e3779b97f4a7c15ULL);
    f.yields = 0;
    f.resumes = 0;
    f.steps = 0;
    f.user_arg = arg;

    if (!f.stack.init(FIBER_STACK_BYTES)) {
        return -1;
    }
    if (!f.stack.push_frame(frame_bytes, entry_fn)) {
        return -1;
    }
    active_fibers += 1;
    enqueue_ready(static_cast<uint16_t>(id));
    return static_cast<int32_t>(id);
}

YieldAction Scheduler::send_packet(Fiber *f, uint32_t chan_id, const Packet &pkt) {
    Channel &ch = channels[chan_id];
    if (ch.try_send(pkt)) {
        int32_t waiter = ch.pop_recv_waiter();
        if (waiter >= 0) {
            fibers[waiter].state = FiberState::READY;
            enqueue_ready(static_cast<uint16_t>(waiter));
        }
        return YieldAction::CONTINUE;
    }
    f->state = FiberState::WAIT_CHAN_SEND;
    f->wait_target = static_cast<uint16_t>(chan_id);
    ch.push_send_waiter(static_cast<uint16_t>(f->id));
    return YieldAction::BLOCKED;
}

YieldAction Scheduler::recv_packet(Fiber *f, uint32_t chan_id, Packet *out) {
    Channel &ch = channels[chan_id];
    if (ch.try_recv(out)) {
        int32_t waiter = ch.pop_send_waiter();
        if (waiter >= 0) {
            fibers[waiter].state = FiberState::READY;
            enqueue_ready(static_cast<uint16_t>(waiter));
        }
        return YieldAction::CONTINUE;
    }
    f->state = FiberState::WAIT_CHAN_RECV;
    f->wait_target = static_cast<uint16_t>(chan_id);
    ch.push_recv_waiter(static_cast<uint16_t>(f->id));
    return YieldAction::BLOCKED;
}

YieldAction Scheduler::wait_barrier(Fiber *f, uint32_t *seen_gen) {
    if (*seen_gen == barrier.generation && barrier.arrived == 0 && barrier.wait_n == 0) {
        // First arrival in new generation
    }
    if (*seen_gen != barrier.generation) {
        return YieldAction::CONTINUE;
    }
    barrier.arrived += 1;
    if (barrier.arrived >= barrier.target) {
        barrier.arrived = 0;
        barrier.generation += 1;
        for (uint8_t i = 0; i < barrier.wait_n; ++i) {
            uint16_t wid = barrier.waiters[i];
            fibers[wid].state = FiberState::READY;
            enqueue_ready(wid);
        }
        barrier.wait_n = 0;
        return YieldAction::CONTINUE;
    }
    if (barrier.wait_n < MAX_FIBERS) {
        barrier.waiters[barrier.wait_n++] = static_cast<uint16_t>(f->id);
    }
    f->state = FiberState::WAIT_BARRIER;
    return YieldAction::BLOCKED;
}

YieldAction Scheduler::join_fiber(Fiber *f, uint16_t target_id) {
    if (target_id >= fiber_count || fibers[target_id].state == FiberState::DONE) {
        return YieldAction::CONTINUE;
    }
    f->state = FiberState::WAIT_JOIN;
    f->wait_target = target_id;
    return YieldAction::BLOCKED;
}

bool Scheduler::run_until_done(uint32_t max_switches) {
    while (active_fibers > 0 && context_switches < max_switches) {
        int32_t next_id = dequeue_ready();
        if (next_id < 0) {
            // Wake any joiners whose target already finished
            bool woke_any = false;
            for (uint32_t i = 0; i < fiber_count; ++i) {
                if (fibers[i].state == FiberState::WAIT_JOIN &&
                    fibers[fibers[i].wait_target].state == FiberState::DONE) {
                    fibers[i].state = FiberState::READY;
                    enqueue_ready(static_cast<uint16_t>(i));
                    woke_any = true;
                }
            }
            if (!woke_any) return false;
            continue;
        }

        Fiber *f = &fibers[next_id];
        if (!f->stack.check_canaries()) {
            canary_failures += 1;
            return false;
        }

        f->state = FiberState::RUNNING;
        f->resumes += 1;
        context_switches += 1;

        // Run fiber steps on its shadow stack until it yields, blocks, or completes
        uint32_t slice_budget = 6;
        while (slice_budget > 0 && !f->stack.empty()) {
            ShadowFrameHeader *hdr = f->stack.current_header();
            void *payload = f->stack.current_payload();
            if (!hdr || !hdr->step_fn) {
                return false;
            }

            f->steps += 1;
            global_ticks += 1;
            // Indirect dispatch via call_indirect trampoline into active stack frame
            YieldAction act = hdr->step_fn(f, this, payload);

            if (!f->stack.check_canaries()) {
                canary_failures += 1;
                return false;
            }

            if (act == YieldAction::CONTINUE) {
                slice_budget -= 1;
                continue;
            }
            if (act == YieldAction::COMPLETE) {
                f->stack.pop_frame();
                if (f->stack.empty()) {
                    f->state = FiberState::DONE;
                    active_fibers -= 1;
                    // Wake any fibers waiting to join this fiber
                    for (uint32_t j = 0; j < fiber_count; ++j) {
                        if (fibers[j].state == FiberState::WAIT_JOIN && fibers[j].wait_target == f->id) {
                            fibers[j].state = FiberState::READY;
                            enqueue_ready(static_cast<uint16_t>(j));
                        }
                    }
                    break;
                }
                // Resume caller frame on the fiber's shadow stack
                slice_budget -= 1;
                continue;
            }
            if (act == YieldAction::YIELD) {
                f->yields += 1;
                f->state = FiberState::YIELDED;
                enqueue_ready(static_cast<uint16_t>(f->id));
                break;
            }
            if (act == YieldAction::BLOCKED) {
                f->yields += 1;
                break;
            }
        }

        if (f->state == FiberState::RUNNING) {
            // Time-slice preemption -> cooperative yield
            f->yields += 1;
            f->state = FiberState::YIELDED;
            enqueue_ready(static_cast<uint16_t>(f->id));
        }
    }
    return active_fibers == 0 && canary_failures == 0;
}

} // namespace coro
