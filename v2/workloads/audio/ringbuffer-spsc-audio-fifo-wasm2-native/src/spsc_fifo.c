#include "spsc_fifo.h"
#include <string.h>

void spsc_init(SpscAudioFifo *rb) {
    atomic_store_explicit(&rb->head, 0u, memory_order_relaxed);
    atomic_store_explicit(&rb->tail, 0u, memory_order_relaxed);
    rb->high_watermark = 0u;
    rb->underrun_events = 0u;
    rb->overrun_events = 0u;
    memset(rb->data, 0, sizeof(rb->data));
}

void spsc_seed_indices(SpscAudioFifo *rb, uint32_t initial_idx) {
    atomic_store_explicit(&rb->head, initial_idx, memory_order_relaxed);
    atomic_store_explicit(&rb->tail, initial_idx, memory_order_relaxed);
}

uint32_t spsc_read_available(const SpscAudioFifo *rb) {
    uint32_t h = atomic_load_explicit(&rb->head, memory_order_acquire);
    uint32_t t = atomic_load_explicit(&rb->tail, memory_order_relaxed);
    return h - t;
}

uint32_t spsc_write_available(const SpscAudioFifo *rb) {
    uint32_t h = atomic_load_explicit(&rb->head, memory_order_relaxed);
    uint32_t t = atomic_load_explicit(&rb->tail, memory_order_acquire);
    return SPSC_RING_CAP - (h - t);
}

uint32_t spsc_push_block(SpscAudioFifo *rb, const float *src, uint32_t count) {
    uint32_t h = atomic_load_explicit(&rb->head, memory_order_relaxed);
    uint32_t t = atomic_load_explicit(&rb->tail, memory_order_acquire);
    uint32_t avail = SPSC_RING_CAP - (h - t);

    uint32_t to_write = count;
    if (to_write > avail) {
        to_write = avail;
        rb->overrun_events++;
    }
    if (to_write == 0u) {
        return 0u;
    }

    uint32_t idx = h & SPSC_RING_MASK;
    uint32_t first = SPSC_RING_CAP - idx;
    if (first > to_write) {
        first = to_write;
    }
    memcpy(&rb->data[idx], src, (size_t)first * sizeof(float));

    uint32_t second = to_write - first;
    if (second > 0u) {
        memcpy(&rb->data[0], src + first, (size_t)second * sizeof(float));
    }

    atomic_store_explicit(&rb->head, h + to_write, memory_order_release);

    uint32_t fill = (h + to_write) - t;
    if (fill > rb->high_watermark) {
        rb->high_watermark = fill;
    }
    return to_write;
}

uint32_t spsc_pop_block(SpscAudioFifo *rb, float *dst, uint32_t count) {
    uint32_t h = atomic_load_explicit(&rb->head, memory_order_acquire);
    uint32_t t = atomic_load_explicit(&rb->tail, memory_order_relaxed);
    uint32_t avail = h - t;

    uint32_t to_read = count;
    if (to_read > avail) {
        to_read = avail;
        rb->underrun_events++;
    }

    if (to_read > 0u) {
        uint32_t idx = t & SPSC_RING_MASK;
        uint32_t first = SPSC_RING_CAP - idx;
        if (first > to_read) {
            first = to_read;
        }
        memcpy(dst, &rb->data[idx], (size_t)first * sizeof(float));

        uint32_t second = to_read - first;
        if (second > 0u) {
            memcpy(dst + first, &rb->data[0], (size_t)second * sizeof(float));
        }

        atomic_store_explicit(&rb->tail, t + to_read, memory_order_release);
    }

    if (to_read < count) {
        memset(dst + to_read, 0, (size_t)(count - to_read) * sizeof(float));
    }
    return to_read;
}

uint32_t spsc_discard(SpscAudioFifo *rb, uint32_t count) {
    uint32_t h = atomic_load_explicit(&rb->head, memory_order_acquire);
    uint32_t t = atomic_load_explicit(&rb->tail, memory_order_relaxed);
    uint32_t avail = h - t;
    uint32_t drop = count > avail ? avail : count;
    atomic_store_explicit(&rb->tail, t + drop, memory_order_release);
    return drop;
}
