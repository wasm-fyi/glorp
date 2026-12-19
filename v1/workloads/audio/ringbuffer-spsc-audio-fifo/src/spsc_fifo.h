#ifndef SPSC_FIFO_H
#define SPSC_FIFO_H

#include <stdatomic.h>
#include <stdint.h>
#include <stddef.h>

#define SPSC_RING_CAP  1024u
#define SPSC_RING_MASK (SPSC_RING_CAP - 1u)

typedef struct {
    _Alignas(64) _Atomic uint32_t head;
    _Alignas(64) _Atomic uint32_t tail;
    _Alignas(64) float data[SPSC_RING_CAP];
    uint32_t high_watermark;
    uint32_t underrun_events;
    uint32_t overrun_events;
} SpscAudioFifo;

void spsc_init(SpscAudioFifo *rb);
void spsc_seed_indices(SpscAudioFifo *rb, uint32_t initial_idx);
uint32_t spsc_read_available(const SpscAudioFifo *rb);
uint32_t spsc_write_available(const SpscAudioFifo *rb);
uint32_t spsc_push_block(SpscAudioFifo *rb, const float *src, uint32_t count);
uint32_t spsc_pop_block(SpscAudioFifo *rb, float *dst, uint32_t count);
uint32_t spsc_discard(SpscAudioFifo *rb, uint32_t count);

#endif
