#include "lsm.h"

/*
 * Memory64 Sorted-Run Arena, LZ4-Compressed SSTable Builder/Reader,
 * Fractional Cascading Index Builder, and Decompressed Block Cache.
 */

void arena_init(Mem64Arena *a, uint64_t capacity) {
    a->base = (uint8_t *)glorp_malloc((size_t)capacity);
    a->capacity = capacity;
    a->used = 0;
}

uint64_t arena_alloc_append(Mem64Arena *a, const uint8_t *src, uint32_t len) {
    uint64_t aligned = (a->used + 7ULL) & ~7ULL;
    if (aligned + len > a->capacity) {
        /* Wrap/compact safeguard should never trigger with our sized arena */
        __builtin_trap();
    }
    memcpy(a->base + aligned, src, len);
    a->used = aligned + len;
    return aligned;
}

/* Flush one 4 KiB raw block: compress with vendored LZ4, checksum with XXH64, append to mem64 arena */
static void flush_sst_block(
    LsmEngine *eng,
    SortedRun *run,
    const uint8_t *raw_buf,
    uint32_t raw_len,
    uint32_t num_entries,
    uint64_t min_key,
    uint64_t max_key
) {
    uint8_t comp_buf[LSM_BLOCK_COMP_CAP];
    int csz = LZ4_compress_default((const char *)raw_buf, (char *)comp_buf,
                                   (int)raw_len, (int)LSM_BLOCK_COMP_CAP);
    if (csz <= 0) {
        __builtin_trap();
    }

    uint64_t bhash = XXH64(comp_buf, (size_t)csz, 0x243F6A8885A308D3ULL);
    uint64_t off = arena_alloc_append(&eng->arena, comp_buf, (uint32_t)csz);

    uint32_t bidx = run->num_blocks++;
    FenceEntry *f = &run->fences[bidx];
    f->min_key = min_key;
    f->max_key = max_key;
    f->arena_off = off;
    f->comp_len = (uint32_t)csz;
    f->raw_len = raw_len;
    f->num_entries = num_entries;
    f->cascade_lo = 0;
    f->cascade_hi = 0;
    f->block_xxh64 = bhash;

    run->raw_bytes += raw_len;
    run->comp_bytes += (uint32_t)csz;
}

SortedRun *sstable_flush_memtable(LsmEngine *eng) {
    if (eng->mem.count == 0) return NULL;

    SortedRun *run = (SortedRun *)glorp_calloc(1, sizeof(SortedRun));
    run->run_id = eng->next_run_id++;
    run->tier_level = 0;
    run->fences = (FenceEntry *)glorp_calloc(LSM_MAX_FENCES_RUN, sizeof(FenceEntry));
    bloom_init(&run->bloom, eng->mem.count);

    uint8_t raw_buf[LSM_BLOCK_RAW_CAP];
    uint32_t raw_pos = 0;
    uint32_t blk_entries = 0;
    uint64_t blk_min = 0, blk_max = 0;

    bool have_prev_key = false;
    uint64_t prev_key = 0;
    bool first_run_key = true;

    const SkipNode *cur = eng->mem.head->next[0];
    while (cur) {
        /* Deduplicate multiple versions of the same key within a single MemTable flush */
        if (have_prev_key && cur->key == prev_key) {
            eng->stats.versions_deduped++;
            cur = cur->next[0];
            continue;
        }
        have_prev_key = true;
        prev_key = cur->key;

        uint32_t rec_sz = (uint32_t)sizeof(BlockEntryHdr) + cur->val_len;
        if (blk_entries > 0 && raw_pos + rec_sz > LSM_BLOCK_RAW_CAP) {
            flush_sst_block(eng, run, raw_buf, raw_pos, blk_entries, blk_min, blk_max);
            raw_pos = 0;
            blk_entries = 0;
        }

        if (blk_entries == 0) blk_min = cur->key;
        blk_max = cur->key;
        if (first_run_key) {
            run->min_key = cur->key;
            first_run_key = false;
        }
        run->max_key = cur->key;

        BlockEntryHdr eh;
        memset(&eh, 0, sizeof(eh));
        eh.key = cur->key;
        eh.seqno = cur->seqno;
        eh.val_len = (uint16_t)cur->val_len;
        eh.kind = cur->kind;
        memcpy(raw_buf + raw_pos, &eh, sizeof(eh));
        raw_pos += (uint32_t)sizeof(eh);
        if (cur->val_len > 0) {
            memcpy(raw_buf + raw_pos, cur->val, cur->val_len);
            raw_pos += cur->val_len;
        }

        bloom_add(&run->bloom, cur->key);
        blk_entries++;
        run->num_entries++;
        cur = cur->next[0];
    }

    if (blk_entries > 0) {
        flush_sst_block(eng, run, raw_buf, raw_pos, blk_entries, blk_min, blk_max);
    }

    eng->stats.flushes++;
    eng->stats.bytes_written_flush += run->comp_bytes;

    /* Reset MemTable for next write batch */
    uint64_t next_seed = eng->mem.rng_state ^ eng->mem.wal_hash;
    memtable_init(&eng->mem, next_seed);
    return run;
}

const CacheSlot *sstable_load_block(LsmEngine *eng, const SortedRun *run, uint32_t block_idx) {
    uint64_t tag = (run->run_id * 0x9E3779B97F4A7C15ULL) ^ ((uint64_t)block_idx * 0xBF58476D1CE4E5B9ULL);
    uint32_t slot_idx = (uint32_t)(tag & (LSM_CACHE_SLOTS - 1u));
    CacheSlot *slot = &eng->cache[slot_idx];

    if (slot->valid && slot->run_id == run->run_id && slot->block_idx == block_idx) {
        eng->stats.cache_hits++;
        return slot;
    }

    eng->stats.cache_misses++;
    const FenceEntry *f = &run->fences[block_idx];
    const uint8_t *comp_ptr = eng->arena.base + f->arena_off;

    /* Verify XXH64 block checksum before LZ4 decompression */
    uint64_t got_hash = XXH64(comp_ptr, f->comp_len, 0x243F6A8885A308D3ULL);
    if (got_hash != f->block_xxh64) {
        __builtin_trap();
    }

    int dec = LZ4_decompress_safe((const char *)comp_ptr, (char *)slot->data,
                                  (int)f->comp_len, (int)LSM_BLOCK_RAW_CAP);
    if (dec != (int)f->raw_len) {
        __builtin_trap();
    }

    slot->run_id = run->run_id;
    slot->block_idx = block_idx;
    slot->raw_len = f->raw_len;
    slot->num_entries = f->num_entries;
    slot->valid = 1;
    return slot;
}

/*
 * Search fence pointers within [lo, hi] (inclusive) for the block whose
 * [min_key, max_key] may contain `key`. Returns block index or UINT32_MAX.
 * Uses Wasm 3.0 relaxed_laneselect during branchless narrowing.
 */
uint32_t sstable_find_fence(const SortedRun *run, uint64_t key, uint32_t lo, uint32_t hi) {
    if (run->num_blocks == 0) return UINT32_MAX;
    if (hi >= run->num_blocks) hi = run->num_blocks - 1u;
    if (lo > hi) return UINT32_MAX;

    if (key < run->fences[lo].min_key || key > run->fences[hi].max_key) {
        return UINT32_MAX;
    }

    uint32_t l = lo, r = hi;
    while (l < r) {
        uint32_t mid = l + ((r - l) >> 1);
        uint64_t mmax = run->fences[mid].max_key;
        /* Branchless narrowing via Wasm 3.0 i32x4.relaxed_laneselect */
        v128_t v_mask = wasm_i32x4_splat(mmax < key ? -1 : 0);
        v128_t v_new_l = wasm_i32x4_splat((int32_t)(mid + 1u));
        v128_t v_old_l = wasm_i32x4_splat((int32_t)l);
        v128_t v_old_r = wasm_i32x4_splat((int32_t)r);
        v128_t v_new_r = wasm_i32x4_splat((int32_t)mid);

        l = (uint32_t)wasm_i32x4_extract_lane(wasm_i32x4_relaxed_laneselect(v_new_l, v_old_l, v_mask), 0);
        r = (uint32_t)wasm_i32x4_extract_lane(wasm_i32x4_relaxed_laneselect(v_old_r, v_new_r, v_mask), 0);
    }

    if (key >= run->fences[l].min_key && key <= run->fences[l].max_key) {
        return l;
    }
    return UINT32_MAX;
}

bool sstable_search_block(const CacheSlot *blk, uint64_t key, LookupResult *out, bool *is_tombstone) {
    uint32_t pos = 0;
    for (uint32_t i = 0; i < blk->num_entries; i++) {
        BlockEntryHdr eh;
        memcpy(&eh, blk->data + pos, sizeof(eh));
        pos += (uint32_t)sizeof(eh);
        if (eh.key == key) {
            if (eh.kind == LSM_KIND_TOMBSTONE) {
                *is_tombstone = true;
                out->found = false;
                out->seqno = eh.seqno;
                return true;
            }
            *is_tombstone = false;
            out->found = true;
            out->seqno = eh.seqno;
            out->val_len = eh.val_len;
            if (eh.val_len > 0) {
                memcpy(out->val, blk->data + pos, eh.val_len);
            }
            return true;
        }
        if (eh.key > key) {
            return false;
        }
        pos += eh.val_len;
    }
    return false;
}

/*
 * Build Fractional Cascading pointers between adjacent sorted runs R[r] -> R[r+1].
 * For each fence block i in R[r], precomputes the tight fence bracket [cascade_lo, cascade_hi]
 * in R[r+1] covering [R[r].fences[i].min_key, R[r].fences[i].max_key].
 */
void lsm_rebuild_cascades(LsmEngine *eng) {
    if (eng->num_runs < 2) return;
    for (uint32_t r = 0; r + 1 < eng->num_runs; r++) {
        SortedRun *upper = eng->runs[r];
        const SortedRun *lower = eng->runs[r + 1];
        if (lower->num_blocks == 0) continue;

        uint32_t j_lo = 0;
        uint32_t j_hi = 0;
        for (uint32_t i = 0; i < upper->num_blocks; i++) {
            FenceEntry *uf = &upper->fences[i];
            while (j_lo + 1 < lower->num_blocks && lower->fences[j_lo].max_key < uf->min_key) {
                j_lo++;
            }
            if (j_hi < j_lo) j_hi = j_lo;
            while (j_hi + 1 < lower->num_blocks && lower->fences[j_hi + 1].min_key <= uf->max_key) {
                j_hi++;
            }
            uf->cascade_lo = j_lo;
            uf->cascade_hi = j_hi;
        }
    }
}
