#pragma once
#include <stdint.h>
#include "fiber.hpp"

namespace coro {

static constexpr uint32_t CHAN_CAP = 16;
static constexpr uint32_t MAX_CHANNELS = 4;

struct Packet {
    uint64_t value;
    uint32_t tag;
    uint32_t seq;
};

struct Channel {
    Packet buf[CHAN_CAP];
    uint32_t head;
    uint32_t tail;
    uint32_t count;
    uint32_t total_sent;
    uint32_t total_recv;
    uint16_t send_waiters[MAX_FIBERS];
    uint8_t send_wait_n;
    uint16_t recv_waiters[MAX_FIBERS];
    uint8_t recv_wait_n;

    void init();
    bool try_send(const Packet &pkt);
    bool try_recv(Packet *out);
    void push_send_waiter(uint16_t fid);
    void push_recv_waiter(uint16_t fid);
    int32_t pop_send_waiter();
    int32_t pop_recv_waiter();
};

struct Barrier {
    uint32_t target;
    uint32_t arrived;
    uint32_t generation;
    uint16_t waiters[MAX_FIBERS];
    uint8_t wait_n;

    void init(uint32_t count);
};

} // namespace coro
