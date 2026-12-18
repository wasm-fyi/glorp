#include "lru_k.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdlib.h>
#include <string.h>

static void stamp_page(uint8_t *page) {
    uint32_t h = XXH32(page, PAGE_PAYLOAD, 0x4C525532u);
    page[PAGE_PAYLOAD + 0] = (uint8_t)(h & 0xFFu);
    page[PAGE_PAYLOAD + 1] = (uint8_t)((h >> 8) & 0xFFu);
    page[PAGE_PAYLOAD + 2] = (uint8_t)((h >> 16) & 0xFFu);
    page[PAGE_PAYLOAD + 3] = (uint8_t)((h >> 24) & 0xFFu);
}

static bool verify_page(const uint8_t *page) {
    uint32_t h = XXH32(page, PAGE_PAYLOAD, 0x4C525532u);
    uint32_t got = (uint32_t)page[PAGE_PAYLOAD + 0]
                 | ((uint32_t)page[PAGE_PAYLOAD + 1] << 8)
                 | ((uint32_t)page[PAGE_PAYLOAD + 2] << 16)
                 | ((uint32_t)page[PAGE_PAYLOAD + 3] << 24);
    return h == got;
}

static inline uint32_t pt_hash(uint32_t page_id) {
    return (uint32_t)(XXH32(&page_id, sizeof(page_id), 0x9E3779B9u) & (PT_CAP - 1u));
}

static int32_t pt_find(const PtSlot *pt, uint32_t page_id) {
    uint32_t idx = pt_hash(page_id);
    for (uint32_t p = 0; p < PT_CAP; p++) {
        const PtSlot *s = &pt[idx];
        if (s->state == 0) return -1;
        if (s->state == 1 && s->page_id == page_id) return (int32_t)s->frame_id;
        idx = (idx + 1u) & (PT_CAP - 1u);
    }
    return -1;
}

static void pt_insert(PtSlot *pt, uint32_t page_id, uint16_t frame_id) {
    uint32_t idx = pt_hash(page_id);
    int32_t tomb = -1;
    for (uint32_t p = 0; p < PT_CAP; p++) {
        PtSlot *s = &pt[idx];
        if (s->state == 0) {
            uint32_t target = (tomb >= 0) ? (uint32_t)tomb : idx;
            pt[target].page_id = page_id;
            pt[target].frame_id = frame_id;
            pt[target].state = 1;
            return;
        }
        if (s->state == 2 && tomb < 0) tomb = (int32_t)idx;
        if (s->state == 1 && s->page_id == page_id) {
            s->frame_id = frame_id;
            return;
        }
        idx = (idx + 1u) & (PT_CAP - 1u);
    }
    if (tomb >= 0) {
        pt[tomb].page_id = page_id;
        pt[tomb].frame_id = frame_id;
        pt[tomb].state = 1;
    }
}

static void pt_remove(PtSlot *pt, uint32_t page_id) {
    uint32_t idx = pt_hash(page_id);
    for (uint32_t p = 0; p < PT_CAP; p++) {
        PtSlot *s = &pt[idx];
        if (s->state == 0) return;
        if (s->state == 1 && s->page_id == page_id) {
            s->state = 2;
            s->page_id = 0xFFFFFFFFu;
            return;
        }
        idx = (idx + 1u) & (PT_CAP - 1u);
    }
}

bool lruk_init(LruKPool *pool) {
    memset(pool, 0, sizeof(*pool));
    pool->frames = (BufferFrame *)calloc(POOL_FRAMES, sizeof(BufferFrame));
    pool->history = (LruKHistory *)calloc(HIST_CAP, sizeof(LruKHistory));
    pool->pt = (PtSlot *)calloc(PT_CAP, sizeof(PtSlot));
    pool->disk = (uint8_t *)malloc((size_t)DISK_PAGES * PAGE_BYTES);
    if (!pool->frames || !pool->history || !pool->pt || !pool->disk) {
        return false;
    }
    for (uint32_t p = 0; p < DISK_PAGES; p++) {
        uint8_t *page = pool->disk + (size_t)p * PAGE_BYTES;
        for (uint32_t b = 0; b < PAGE_PAYLOAD; b++) {
            page[b] = (uint8_t)((p * 73u + b * 29u + 11u) & 0xFFu);
        }
        stamp_page(page);
    }
    return true;
}

void lruk_destroy(LruKPool *pool) {
    free(pool->frames);
    free(pool->history);
    free(pool->pt);
    free(pool->disk);
}

static void update_history(LruKPool *pool, uint32_t page_id, bool in_pool) {
    LruKHistory *h = &pool->history[page_id];
    uint32_t t = pool->clock_tick;

    if (!h->valid) {
        h->valid = true;
        h->hist[0] = t;
        h->hist[1] = 0; /* sentinel: infinite backward-2 distance */
        h->last = t;
        return;
    }

    if (in_pool && (t - h->last) <= CORR_PERIOD) {
        /* Correlated reference: extend current burst without shifting penultimate slot */
        h->last = t;
    } else {
        uint32_t corr_period = h->last - h->hist[0];
        h->hist[1] = h->hist[0] ? (h->hist[0] + corr_period) : 0u;
        h->hist[0] = t;
        h->last = t;
    }
}

static int32_t select_victim_lruk(const LruKPool *pool) {
    /* Prefer free frame */
    for (uint32_t i = 0; i < POOL_FRAMES; i++) {
        if (!pool->frames[i].occupied) return (int32_t)i;
    }

    uint32_t t = pool->clock_tick;
    int32_t best = -1;
    uint32_t best_k2 = 0xFFFFFFFFu;
    uint32_t best_k1 = 0xFFFFFFFFu;

    /* Pass 1: eligible frames outside correlated reference window */
    for (uint32_t i = 0; i < POOL_FRAMES; i++) {
        const BufferFrame *f = &pool->frames[i];
        if (f->pin_count > 0) continue;
        const LruKHistory *h = &pool->history[f->page_id];
        if ((t - h->last) <= CORR_PERIOD) continue;
        uint32_t k2 = h->hist[1];
        uint32_t k1 = h->hist[0];
        if (best < 0 || k2 < best_k2 || (k2 == best_k2 && k1 < best_k1)) {
            best = (int32_t)i;
            best_k2 = k2;
            best_k1 = k1;
        }
    }
    if (best >= 0) return best;

    /* Pass 2 fallback: any unpinned frame regardless of correlated window */
    for (uint32_t i = 0; i < POOL_FRAMES; i++) {
        const BufferFrame *f = &pool->frames[i];
        if (f->pin_count > 0) continue;
        const LruKHistory *h = &pool->history[f->page_id];
        uint32_t k2 = h->hist[1];
        uint32_t k1 = h->hist[0];
        if (best < 0 || k2 < best_k2 || (k2 == best_k2 && k1 < best_k1)) {
            best = (int32_t)i;
            best_k2 = k2;
            best_k1 = k1;
        }
    }
    return best;
}

bool lruk_access(LruKPool *pool, uint32_t page_id, bool write_op, uint8_t xor_val, bool keep_pinned) {
    if (page_id >= DISK_PAGES) return false;
    pool->clock_tick++;

    int32_t fid = pt_find(pool->pt, page_id);
    if (fid >= 0) {
        BufferFrame *f = &pool->frames[fid];
        if (!verify_page(f->data)) return false;
        pool->hits++;
        if (page_id < 32u) pool->hot_hits++;
        update_history(pool, page_id, true);
        if (keep_pinned) f->pin_count++;
        if (write_op) {
            f->data[(pool->clock_tick * 13u) % PAGE_PAYLOAD] ^= xor_val;
            stamp_page(f->data);
            f->dirty = true;
        }
        return true;
    }

    pool->misses++;
    int32_t victim = select_victim_lruk(pool);
    if (victim < 0) return false;

    BufferFrame *vf = &pool->frames[victim];
    if (vf->occupied) {
        if (vf->dirty) {
            stamp_page(vf->data);
            memcpy(pool->disk + (size_t)vf->page_id * PAGE_BYTES, vf->data, PAGE_BYTES);
            pool->flushes++;
        }
        pt_remove(pool->pt, vf->page_id);
        pool->evictions++;
    }

    const uint8_t *disk_page = pool->disk + (size_t)page_id * PAGE_BYTES;
    if (!verify_page(disk_page)) return false;
    memcpy(vf->data, disk_page, PAGE_BYTES);
    vf->page_id = page_id;
    vf->pin_count = keep_pinned ? 1u : 0u;
    vf->dirty = false;
    vf->occupied = true;
    pt_insert(pool->pt, page_id, (uint16_t)victim);

    update_history(pool, page_id, false);
    if (write_op) {
        vf->data[(pool->clock_tick * 13u) % PAGE_PAYLOAD] ^= xor_val;
        stamp_page(vf->data);
        vf->dirty = true;
    }
    return true;
}

bool lruk_unpin(LruKPool *pool, uint32_t page_id, bool dirty) {
    int32_t fid = pt_find(pool->pt, page_id);
    if (fid < 0) return false;
    BufferFrame *f = &pool->frames[fid];
    if (f->pin_count == 0) return false;
    f->pin_count--;
    if (dirty) f->dirty = true;
    return true;
}

bool lruk_flush_all(LruKPool *pool) {
    for (uint32_t i = 0; i < POOL_FRAMES; i++) {
        BufferFrame *f = &pool->frames[i];
        if (f->occupied && f->dirty) {
            stamp_page(f->data);
            memcpy(pool->disk + (size_t)f->page_id * PAGE_BYTES, f->data, PAGE_BYTES);
            f->dirty = false;
            pool->flushes++;
        }
    }
    return true;
}

uint64_t lruk_verify_disk(const LruKPool *pool) {
    uint64_t acc = glorp_fnv1a64_init();
    for (uint32_t p = 0; p < DISK_PAGES; p++) {
        const uint8_t *page = pool->disk + (size_t)p * PAGE_BYTES;
        if (!verify_page(page)) return 0;
        uint64_t h = XXH64(page, PAGE_BYTES, 0x123456789ABCDEF0ULL);
        acc = glorp_fnv1a64_u64(acc, h);
    }
    return acc;
}

uint64_t simulate_plain_lru_hits(const uint32_t *trace, size_t n, uint32_t hot_limit) {
    uint32_t pids[POOL_FRAMES];
    uint32_t last_use[POOL_FRAMES];
    bool occ[POOL_FRAMES];
    memset(occ, 0, sizeof(occ));

    uint64_t hot_hits = 0;
    for (size_t step = 0; step < n; step++) {
        uint32_t pid = trace[step];
        int32_t found = -1;
        for (uint32_t i = 0; i < POOL_FRAMES; i++) {
            if (occ[i] && pids[i] == pid) {
                found = (int32_t)i;
                break;
            }
        }
        if (found >= 0) {
            last_use[found] = (uint32_t)(step + 1);
            if (pid < hot_limit) hot_hits++;
        } else {
            uint32_t victim = 0;
            bool empty_found = false;
            for (uint32_t i = 0; i < POOL_FRAMES; i++) {
                if (!occ[i]) { victim = i; empty_found = true; break; }
            }
            if (!empty_found) {
                uint32_t oldest = 0xFFFFFFFFu;
                for (uint32_t i = 0; i < POOL_FRAMES; i++) {
                    if (last_use[i] < oldest) { oldest = last_use[i]; victim = i; }
                }
            }
            occ[victim] = true;
            pids[victim] = pid;
            last_use[victim] = (uint32_t)(step + 1);
        }
    }
    return hot_hits;
}
