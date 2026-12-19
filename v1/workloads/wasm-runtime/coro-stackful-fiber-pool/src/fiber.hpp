#pragma once
#include <stdint.h>
#include <stddef.h>

namespace coro {

static constexpr uint32_t MAX_FIBERS = 16;
static constexpr uint32_t FIBER_STACK_BYTES = 8192;
static constexpr uint64_t STACK_CANARY = 0xC05057AC4BADC0DEULL;

enum class FiberState : uint8_t {
    READY = 0,
    RUNNING = 1,
    YIELDED = 2,
    WAIT_CHAN_RECV = 3,
    WAIT_CHAN_SEND = 4,
    WAIT_BARRIER = 5,
    WAIT_JOIN = 6,
    DONE = 7
};

enum class YieldAction : uint8_t {
    CONTINUE = 0,
    YIELD = 1,
    BLOCKED = 2,
    COMPLETE = 3
};

struct Fiber;
class Scheduler;

// Continuation frame header pushed onto a fiber's partitioned shadow stack
using FrameStepFn = YieldAction (*)(Fiber *f, Scheduler *sched, void *frame_ptr);

struct ShadowFrameHeader {
    FrameStepFn step_fn;
    uint32_t prev_offset;
    uint32_t frame_size;
    uint32_t pc;
    uint32_t magic;
};

struct ShadowStack {
    uint8_t *base;
    uint32_t capacity;
    uint32_t sp;
    uint32_t top_frame_off;
    uint32_t high_water;
    uint32_t frames_pushed;
    uint32_t frames_popped;

    bool init(uint32_t bytes);
    bool check_canaries() const;
    void *push_frame(uint32_t payload_bytes, FrameStepFn fn);
    void pop_frame();
    ShadowFrameHeader *current_header();
    void *current_payload();
    bool empty() const { return top_frame_off == UINT32_MAX; }
};

struct Fiber {
    uint32_t id;
    uint8_t priority;
    FiberState state;
    uint16_t wait_target;
    ShadowStack stack;
    uint64_t result;
    uint64_t checksum;
    uint32_t yields;
    uint32_t resumes;
    uint32_t steps;
    void *user_arg;
};

} // namespace coro
