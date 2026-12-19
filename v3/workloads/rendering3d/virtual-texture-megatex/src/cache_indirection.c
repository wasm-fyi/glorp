#include "svt.h"
#include "lz4.h"
#include "xxhash.h"

void svt_cache_init(PageCacheManager *mgr) {
    mgr->tick = 1u;
    mgr->cache_hits = 0;
    mgr->cache_misses = 0;
    mgr->evictions = 0;
    mgr->lz4_bytes_streamed = 0;
    mgr->indir_updates = 0;
    for (uint32_t i = 0; i < SVT_PHYS_SLOTS; i++) {
        mgr->slots[i].vpage_id = -1;
        mgr->slots[i].last_used_tick = 0;
        mgr->slots[i].hit_count = 0;
    }
    svt_mem_reset();
}

static int32_t find_resident_slot(const PageCacheManager *mgr, uint32_t vpage_id) {
    for (uint32_t i = 0; i < SVT_PHYS_SLOTS; i++) {
        if (mgr->slots[i].vpage_id == (int32_t)vpage_id) {
            return (int32_t)i;
        }
    }
    return -1;
}

int32_t svt_cache_stream_page(PageCacheManager *mgr, const VirtualBackingStore *store,
                              uint32_t vpage_id, uint8_t *decompress_scratch) {
    mgr->tick++;
    int32_t existing = find_resident_slot(mgr, vpage_id);
    if (existing >= 0) {
        mgr->cache_hits++;
        mgr->slots[existing].last_used_tick = mgr->tick;
        mgr->slots[existing].hit_count++;
        return existing;
    }

    mgr->cache_misses++;

    /* Choose free slot or LRU victim (preferring not to evict root mip-2 pages if avoidable) */
    uint32_t victim = 0u;
    uint32_t best_score = 0xFFFFFFFFu;
    for (uint32_t i = 0; i < SVT_PHYS_SLOTS; i++) {
        if (mgr->slots[i].vpage_id < 0) {
            victim = i;
            best_score = 0u;
            break;
        }
        uint32_t age_tick = mgr->slots[i].last_used_tick;
        const VirtualPageEntry *ve = &store->pages[mgr->slots[i].vpage_id];
        uint32_t pin_bias = (ve->mip == 2u) ? 100000u : 0u;
        uint32_t score = age_tick + pin_bias;
        if (score < best_score) {
            best_score = score;
            victim = i;
        }
    }

    if (mgr->slots[victim].vpage_id >= 0) {
        mgr->evictions++;
    }

    /* Stream & LZ4-decompress virtual page from backing store -> $phys_cache */
    const VirtualPageEntry *entry = &store->pages[vpage_id];
    int dec = LZ4_decompress_safe((const char *)entry->lz4_data, (char *)decompress_scratch,
                                  entry->lz4_bytes, (int)SVT_PAGE_BYTES);
    if (dec == (int)SVT_PAGE_BYTES) {
        uint64_t check = XXH64(decompress_scratch, SVT_PAGE_BYTES, 0x9e3779b97f4a7c15ULL);
        if (check == entry->raw_xxh64) {
            svt_upload_page((int32_t)victim, decompress_scratch);
            mgr->lz4_bytes_streamed += (uint64_t)entry->lz4_bytes;
        }
    }

    mgr->slots[victim].vpage_id = (int32_t)vpage_id;
    mgr->slots[victim].last_used_tick = mgr->tick;
    mgr->slots[victim].hit_count = 1;
    return (int32_t)victim;
}

/* Pack indirection entry into $indirection:
 * bits 0..7   : physical slot
 * bits 8..11  : effective mip level (may be coarser fallback!)
 * bit 12      : valid flag (1 = resident)
 */
void svt_rebuild_indirection(PageCacheManager *mgr) {
    mgr->indir_updates++;
    for (uint32_t udim = 0; udim < SVT_NUM_UDIMS; udim++) {
        for (uint32_t mip = 0; mip < SVT_MAX_MIPS; mip++) {
            uint32_t dim = 4u >> mip;
            for (uint32_t py = 0; py < dim; py++) {
                for (uint32_t px = 0; px < dim; px++) {
                    uint32_t idx = svt_vpage_index(udim, mip, px, py);
                    int32_t packed = 0;
                    for (uint32_t m = mip; m < SVT_MAX_MIPS; m++) {
                        uint32_t shift = m - mip;
                        uint32_t cand_id = svt_vpage_index(udim, m, px >> shift, py >> shift);
                        int32_t slot = find_resident_slot(mgr, cand_id);
                        if (slot >= 0) {
                            packed = (1 << 12) | ((int32_t)m << 8) | slot;
                            break;
                        }
                    }
                    svt_indir_write((int32_t)idx, packed);
                }
            }
        }
    }
}

uint32_t svt_lookup_indirection(uint32_t udim, uint32_t mip, uint32_t px, uint32_t py) {
    uint32_t idx = svt_vpage_index(udim, mip, px, py);
    return (uint32_t)svt_indir_read((int32_t)idx);
}
