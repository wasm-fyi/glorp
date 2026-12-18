#ifndef LRU_K_H
#define LRU_K_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define POOL_FRAMES   48u
#define DISK_PAGES    512u
#define PAGE_BYTES    128u
#define PAGE_PAYLOAD  (PAGE_BYTES - 4u)
#define HIST_CAP      512u
#define CORR_PERIOD   3u
#define PT_CAP        128u

typedef struct {
    uint32_t page_id;
    uint16_t pin_count;
    bool occupied;
    bool dirty;
    uint8_t data[PAGE_BYTES];
} BufferFrame;

typedef struct {
    uint32_t hist[2]; /* hist[0] = most recent uncorrelated tick, hist[1] = penultimate tick */
    uint32_t last;    /* most recent reference tick (including correlated) */
    bool valid;
} LruKHistory;

typedef struct {
    uint32_t page_id;
    uint16_t frame_id;
    uint8_t state; /* 0=empty, 1=occupied, 2=tombstone */
} PtSlot;

typedef struct {
    BufferFrame *frames;
    LruKHistory *history;
    PtSlot *pt;
    uint8_t *disk;
    uint32_t clock_tick;
    uint64_t hits;
    uint64_t misses;
    uint64_t evictions;
    uint64_t flushes;
    uint64_t hot_hits;
} LruKPool;

bool lruk_init(LruKPool *pool);
void lruk_destroy(LruKPool *pool);
bool lruk_access(LruKPool *pool, uint32_t page_id, bool write_op, uint8_t xor_val, bool keep_pinned);
bool lruk_unpin(LruKPool *pool, uint32_t page_id, bool dirty);
bool lruk_flush_all(LruKPool *pool);
uint64_t lruk_verify_disk(const LruKPool *pool);

/* Simple baseline LRU simulator over the same frame count for anti-pollution comparison */
uint64_t simulate_plain_lru_hits(const uint32_t *trace, size_t n, uint32_t hot_limit);

#endif /* LRU_K_H */
