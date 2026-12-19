#include "channel.hpp"

namespace coro {

void Channel::init() {
    head = 0;
    tail = 0;
    count = 0;
    total_sent = 0;
    total_recv = 0;
    send_wait_n = 0;
    recv_wait_n = 0;
}

bool Channel::try_send(const Packet &pkt) {
    if (count >= CHAN_CAP) return false;
    buf[tail] = pkt;
    tail = (tail + 1u) % CHAN_CAP;
    count += 1;
    total_sent += 1;
    return true;
}

bool Channel::try_recv(Packet *out) {
    if (count == 0) return false;
    *out = buf[head];
    head = (head + 1u) % CHAN_CAP;
    count -= 1;
    total_recv += 1;
    return true;
}

void Channel::push_send_waiter(uint16_t fid) {
    if (send_wait_n < MAX_FIBERS) {
        send_waiters[send_wait_n++] = fid;
    }
}

void Channel::push_recv_waiter(uint16_t fid) {
    if (recv_wait_n < MAX_FIBERS) {
        recv_waiters[recv_wait_n++] = fid;
    }
}

int32_t Channel::pop_send_waiter() {
    if (send_wait_n == 0) return -1;
    uint16_t fid = send_waiters[0];
    for (uint8_t i = 1; i < send_wait_n; ++i) {
        send_waiters[i - 1] = send_waiters[i];
    }
    send_wait_n -= 1;
    return static_cast<int32_t>(fid);
}

int32_t Channel::pop_recv_waiter() {
    if (recv_wait_n == 0) return -1;
    uint16_t fid = recv_waiters[0];
    for (uint8_t i = 1; i < recv_wait_n; ++i) {
        recv_waiters[i - 1] = recv_waiters[i];
    }
    recv_wait_n -= 1;
    return static_cast<int32_t>(fid);
}

void Barrier::init(uint32_t count) {
    target = count;
    arrived = 0;
    generation = 0;
    wait_n = 0;
}

} // namespace coro
