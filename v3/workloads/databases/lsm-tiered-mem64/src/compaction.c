#include "lsm.h"

/*
 * RocksDB-Style Size-Tiered Universal Compaction Engine + K-Way Merge Iterator
 * with Write-Amplification (WA) Budget Control & Fractional Cascading Lookups.
 */

typedef struct {
    const SortedRun *run;
    uint32_t block_idx;
    uint32_t entry_idx;
    uint32_t byte_pos;
    uint32_t run_rank;   /* 0 = newest (highest precedence) */
    bool     valid;
    BlockEntryHdr cur_hdr;
    uint8_t  cur_val[LSM_MAX_VAL_LEN];
    uint8_t  raw_blk[LSM_BLOCK_RAW_CAP];
    uint32_t blk_entries;
} RunCursor;

static void cursor_load_block(LsmEngine *eng, RunCursor *c, uint32_t bidx) {
    if (bidx >= c->run->num_blocks) {
        c->valid = false;
        return;
    }
    const FenceEntry *f = &c->run->fences[bidx];
    const uint8_t *comp_ptr = eng->arena.base + f->arena_off;

    /* Verify XXH64 and decompress via vendored LZ4 */
    uint64_t h = XXH64(comp_ptr, f->comp_len, 0x243F6A8885A308D3ULL);
    if (h != f->block_xxh64) __builtin_trap();

    int dec = LZ4_decompress_safe((const char *)comp_ptr, (char *)c->raw_blk,
                                  (int)f->comp_len, (int)LSM_BLOCK_RAW_CAP);
    if (dec != (int)f->raw_len) __builtin_trap();

    c->block_idx = bidx;
    c->entry_idx = 0;
    c->byte_pos = 0;
    c->blk_entries = f->num_entries;
    c->valid = (f->num_entries > 0);
    if (c->valid) {
        memcpy(&c->cur_hdr, c->raw_blk, sizeof(BlockEntryHdr));
        c->byte_pos = (uint32_t)sizeof(BlockEntryHdr);
        if (c->cur_hdr.val_len > 0) {
            memcpy(c->cur_val, c->raw_blk + c->byte_pos, c->cur_hdr.val_len);
            c->byte_pos += c->cur_hdr.val_len;
        }
    }
}

static void cursor_next(LsmEngine *eng, RunCursor *c) {
    if (!c->valid) return;
    c->entry_idx++;
    if (c->entry_idx < c->blk_entries) {
        memcpy(&c->cur_hdr, c->raw_blk + c->byte_pos, sizeof(BlockEntryHdr));
        c->byte_pos += (uint32_t)sizeof(BlockEntryHdr);
        if (c->cur_hdr.val_len > 0) {
            memcpy(c->cur_val, c->raw_blk + c->byte_pos, c->cur_hdr.val_len);
            c->byte_pos += c->cur_hdr.val_len;
        }
    } else {
        cursor_load_block(eng, c, c->block_idx + 1u);
    }
}

static void cursor_seek(LsmEngine *eng, RunCursor *c, uint64_t target_key) {
    if (c->run->num_blocks == 0 || target_key > c->run->max_key) {
        c->valid = false;
        return;
    }
    uint32_t lo = 0, hi = c->run->num_blocks - 1u;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        if (c->run->fences[mid].max_key < target_key) lo = mid + 1u;
        else hi = mid;
    }
    cursor_load_block(eng, c, lo);
    while (c->valid && c->cur_hdr.key < target_key) {
        cursor_next(eng, c);
    }
}

static inline bool cursor_less(const RunCursor *a, const RunCursor *b) {
    if (a->cur_hdr.key != b->cur_hdr.key) return a->cur_hdr.key < b->cur_hdr.key;
    if (a->cur_hdr.seqno != b->cur_hdr.seqno) return a->cur_hdr.seqno > b->cur_hdr.seqno;
    return a->run_rank < b->run_rank;
}

static void flush_compact_block(
    LsmEngine *eng,
    SortedRun *out_run,
    const uint8_t *raw_buf,
    uint32_t raw_len,
    uint32_t blk_entries,
    uint64_t blk_min,
    uint64_t blk_max
) {
    uint8_t comp_buf[LSM_BLOCK_COMP_CAP];
    int csz = LZ4_compress_default((const char *)raw_buf, (char *)comp_buf,
                                   (int)raw_len, (int)LSM_BLOCK_COMP_CAP);
    if (csz <= 0) __builtin_trap();

    uint64_t bhash = XXH64(comp_buf, (size_t)csz, 0x243F6A8885A308D3ULL);
    uint64_t off = arena_alloc_append(&eng->arena, comp_buf, (uint32_t)csz);

    uint32_t bidx = out_run->num_blocks++;
    FenceEntry *f = &out_run->fences[bidx];
    f->min_key = blk_min;
    f->max_key = blk_max;
    f->arena_off = off;
    f->comp_len = (uint32_t)csz;
    f->raw_len = raw_len;
    f->num_entries = blk_entries;
    f->cascade_lo = 0;
    f->cascade_hi = 0;
    f->block_xxh64 = bhash;

    out_run->raw_bytes += raw_len;
    out_run->comp_bytes += (uint32_t)csz;
}

void lsm_force_compact_range(LsmEngine *eng, uint32_t start, uint32_t end) {
    if (start >= end || end >= eng->num_runs) return;

    uint32_t k = end - start + 1u;
    bool is_bottommost = (end == eng->num_runs - 1u);

    /* Estimate total entries to size Bloom filter & fence array */
    uint32_t est_entries = 0;
    uint64_t bytes_in = 0;
    for (uint32_t i = start; i <= end; i++) {
        est_entries += eng->runs[i]->num_entries;
        bytes_in += eng->runs[i]->comp_bytes;
    }
    eng->stats.bytes_read_compact += bytes_in;

    RunCursor *cursors = (RunCursor *)glorp_calloc(k, sizeof(RunCursor));
    uint32_t heap[LSM_MAX_RUNS];
    uint32_t heap_sz = 0;

    for (uint32_t i = 0; i < k; i++) {
        cursors[i].run = eng->runs[start + i];
        cursors[i].run_rank = i;
        cursor_load_block(eng, &cursors[i], 0);
        if (cursors[i].valid) {
            uint32_t pos = heap_sz++;
            heap[pos] = i;
            while (pos > 0) {
                uint32_t p = (pos - 1u) >> 1;
                if (cursor_less(&cursors[heap[pos]], &cursors[heap[p]])) {
                    uint32_t tmp = heap[pos]; heap[pos] = heap[p]; heap[p] = tmp;
                    pos = p;
                } else break;
            }
        }
    }

    SortedRun *merged = (SortedRun *)glorp_calloc(1, sizeof(SortedRun));
    merged->run_id = eng->next_run_id++;
    merged->tier_level = (uint8_t)(eng->runs[end]->tier_level + 1u);
    merged->fences = (FenceEntry *)glorp_calloc(LSM_MAX_FENCES_RUN, sizeof(FenceEntry));
    bloom_init(&merged->bloom, est_entries > 0 ? est_entries : 16u);

    uint8_t raw_buf[LSM_BLOCK_RAW_CAP];
    uint32_t raw_pos = 0;
    uint32_t blk_entries = 0;
    uint64_t blk_min = 0, blk_max = 0;
    bool have_last = false;
    uint64_t last_key = 0;
    bool first_out = true;

    while (heap_sz > 0) {
        uint32_t top_id = heap[0];
        RunCursor *tc = &cursors[top_id];

        uint64_t key = tc->cur_hdr.key;
        uint64_t seq = tc->cur_hdr.seqno;
        uint8_t  kind = tc->cur_hdr.kind;
        uint16_t vlen = tc->cur_hdr.val_len;
        uint8_t  vcopy[LSM_MAX_VAL_LEN];
        if (vlen > 0) memcpy(vcopy, tc->cur_val, vlen);

        /* Advance cursor and sift-down min-heap */
        cursor_next(eng, tc);
        if (!tc->valid) {
            heap[0] = heap[--heap_sz];
        }
        if (heap_sz > 0) {
            uint32_t pos = 0;
            while (true) {
                uint32_t l = pos * 2u + 1u;
                uint32_t r = l + 1u;
                uint32_t best = pos;
                if (l < heap_sz && cursor_less(&cursors[heap[l]], &cursors[heap[best]])) best = l;
                if (r < heap_sz && cursor_less(&cursors[heap[r]], &cursors[heap[best]])) best = r;
                if (best != pos) {
                    uint32_t tmp = heap[pos]; heap[pos] = heap[best]; heap[best] = tmp;
                    pos = best;
                } else break;
            }
        }

        /* Deduplicate older shadowed versions */
        if (have_last && key == last_key) {
            eng->stats.versions_deduped++;
            continue;
        }
        have_last = true;
        last_key = key;

        /* Garbage-collect tombstones when compacting down to the bottommost run */
        if (is_bottommost && kind == LSM_KIND_TOMBSTONE) {
            eng->stats.tombstones_gc++;
            continue;
        }

        uint32_t rec_sz = (uint32_t)sizeof(BlockEntryHdr) + vlen;
        if (blk_entries > 0 && raw_pos + rec_sz > LSM_BLOCK_RAW_CAP) {
            flush_compact_block(eng, merged, raw_buf, raw_pos, blk_entries, blk_min, blk_max);
            raw_pos = 0;
            blk_entries = 0;
        }

        if (blk_entries == 0) blk_min = key;
        blk_max = key;
        if (first_out) {
            merged->min_key = key;
            first_out = false;
        }
        merged->max_key = key;

        BlockEntryHdr eh;
        memset(&eh, 0, sizeof(eh));
        eh.key = key;
        eh.seqno = seq;
        eh.val_len = vlen;
        eh.kind = kind;
        memcpy(raw_buf + raw_pos, &eh, sizeof(eh));
        raw_pos += (uint32_t)sizeof(eh);
        if (vlen > 0) {
            memcpy(raw_buf + raw_pos, vcopy, vlen);
            raw_pos += vlen;
        }

        bloom_add(&merged->bloom, key);
        blk_entries++;
        merged->num_entries++;
    }

    if (blk_entries > 0) {
        flush_compact_block(eng, merged, raw_buf, raw_pos, blk_entries, blk_min, blk_max);
    }

    /* Replace runs[start..end] with merged run (or drop if all entries were GC'd) */
    for (uint32_t i = start; i <= end; i++) {
        glorp_free(eng->runs[i]->fences);
        glorp_free(eng->runs[i]->bloom.words);
        glorp_free(eng->runs[i]);
    }

    uint32_t tail_count = eng->num_runs - 1u - end;
    if (merged->num_entries > 0) {
        eng->runs[start] = merged;
        for (uint32_t i = 0; i < tail_count; i++) {
            eng->runs[start + 1u + i] = eng->runs[end + 1u + i];
        }
        eng->num_runs = start + 1u + tail_count;
    } else {
        glorp_free(merged->fences);
        glorp_free(merged->bloom.words);
        glorp_free(merged);
        for (uint32_t i = 0; i < tail_count; i++) {
            eng->runs[start + i] = eng->runs[end + 1u + i];
        }
        eng->num_runs = start + tail_count;
    }

    glorp_free(cursors);
    eng->stats.compactions++;
    eng->stats.bytes_written_compact += merged->comp_bytes;
    lsm_rebuild_cascades(eng);
}

/*
 * Universal / Size-Tiered Compaction Picker:
 *  1. Checks size-ratio trigger starting from newest run (tier merging).
 *  2. If run count exceeds `max_runs_budget`, picks the lowest-write-amplification
 *     adjacent run window [best_s .. best_e] to stay within WA budget.
 */
void lsm_maybe_compact(LsmEngine *eng) {
    while (eng->num_runs >= 3) {
        /* Rule 1: Universal size-ratio trigger */
        uint64_t sum_bytes = eng->runs[0]->comp_bytes;
        uint32_t best_end = 0;
        for (uint32_t i = 1; i < eng->num_runs; i++) {
            uint64_t cand = eng->runs[i]->comp_bytes;
            if (sum_bytes * 100ULL >= cand * (100ULL - eng->size_ratio_pct)) {
                best_end = i;
                sum_bytes += cand;
            } else {
                break;
            }
        }
        if (best_end >= 2) {
            lsm_force_compact_range(eng, 0, best_end);
            continue;
        }

        /* Rule 2: Run-count budget exceeded -> pick minimum-WA run group */
        if (eng->num_runs > eng->max_runs_budget) {
            uint32_t target_k = eng->num_runs - eng->max_runs_budget + 1u;
            if (target_k < 2u) target_k = 2u;
            uint32_t best_s = 0;
            uint64_t best_cost = UINT64_MAX;
            for (uint32_t s = 0; s + target_k <= eng->num_runs; s++) {
                uint64_t cost = 0;
                for (uint32_t j = 0; j < target_k; j++) {
                    cost += eng->runs[s + j]->comp_bytes;
                }
                if (cost < best_cost) {
                    best_cost = cost;
                    best_s = s;
                }
            }
            lsm_force_compact_range(eng, best_s, best_s + target_k - 1u);
            continue;
        }
        break;
    }
}

/*
 * Point Lookup across MemTable + Sorted Runs using Blocked SIMD Bloom Filters
 * and Fractional Cascading fence brackets!
 */
bool lsm_get(LsmEngine *eng, uint64_t key, LookupResult *out) {
    bool is_tomb = false;
    if (memtable_get(&eng->mem, key, out, &is_tomb)) {
        return !is_tomb && out->found;
    }

    uint32_t casc_lo = 0;
    uint32_t casc_hi = UINT32_MAX;
    bool have_cascade = false;

    for (uint32_t r = 0; r < eng->num_runs; r++) {
        const SortedRun *run = eng->runs[r];
        if (run->num_blocks == 0 || key < run->min_key || key > run->max_key) {
            have_cascade = false;
            continue;
        }

        /* Fast Blocked SIMD Bloom Filter rejection */
        if (!bloom_may_contain(&run->bloom, key)) {
            eng->stats.bloom_rejects++;
            have_cascade = false;
            continue;
        }

        /* Narrow fence search using fractional cascading bracket from run[r-1] */
        uint32_t lo = 0;
        uint32_t hi = run->num_blocks - 1u;
        if (have_cascade && casc_lo <= casc_hi && casc_hi < run->num_blocks) {
            if (key >= run->fences[casc_lo].min_key && key <= run->fences[casc_hi].max_key) {
                lo = casc_lo;
                hi = casc_hi;
                eng->stats.cascade_probes++;
            }
        }

        uint32_t bidx = sstable_find_fence(run, key, lo, hi);
        if (bidx == UINT32_MAX) {
            eng->stats.bloom_false_pos++;
            have_cascade = false;
            continue;
        }

        /* Prepare fractional cascading bracket for run[r+1] */
        casc_lo = run->fences[bidx].cascade_lo;
        casc_hi = run->fences[bidx].cascade_hi;
        have_cascade = true;

        const CacheSlot *blk = sstable_load_block(eng, run, bidx);
        if (sstable_search_block(blk, key, out, &is_tomb)) {
            return !is_tomb && out->found;
        }
        eng->stats.bloom_false_pos++;
    }

    out->found = false;
    return false;
}

/*
 * Multi-Run Merging Range Scan over [lo_key, hi_key] combining MemTable + all SSTable runs,
 * shadowing older versions and suppressing tombstones in streaming order!
 */
ScanResult lsm_range_scan(LsmEngine *eng, uint64_t lo_key, uint64_t hi_key) {
    ScanResult res = { 0, 0xCBF29CE484222325ULL };

    uint32_t nruns = eng->num_runs;
    RunCursor *cursors = (nruns > 0)
        ? (RunCursor *)glorp_calloc(nruns, sizeof(RunCursor))
        : NULL;
    for (uint32_t r = 0; r < nruns; r++) {
        cursors[r].run = eng->runs[r];
        cursors[r].run_rank = r + 1u;
        cursor_seek(eng, &cursors[r], lo_key);
    }

    /* Seek MemTable skiplist to first key >= lo_key */
    const SkipNode *mcur = eng->mem.head;
    for (int lvl = (int)eng->mem.max_level - 1; lvl >= 0; lvl--) {
        while (mcur->next[lvl] && mcur->next[lvl]->key < lo_key) {
            mcur = mcur->next[lvl];
        }
    }
    mcur = mcur->next[0];

    bool have_emitted = false;
    uint64_t last_key = 0;

    while (true) {
        /* Select smallest (key ASC, seqno DESC) across MemTable + all active RunCursors */
        int best_src = -2; /* -1 = memtable, >=0 = run idx */
        uint64_t best_key = UINT64_MAX;
        uint64_t best_seq = 0;

        if (mcur && mcur->key <= hi_key) {
            best_src = -1;
            best_key = mcur->key;
            best_seq = mcur->seqno;
        }

        for (uint32_t r = 0; r < nruns; r++) {
            if (!cursors[r].valid) continue;
            uint64_t ck = cursors[r].cur_hdr.key;
            if (ck > hi_key) {
                cursors[r].valid = false;
                continue;
            }
            uint64_t cs = cursors[r].cur_hdr.seqno;
            if (best_src == -2 || ck < best_key || (ck == best_key && cs > best_seq)) {
                best_src = (int)r;
                best_key = ck;
                best_seq = cs;
            }
        }

        if (best_src == -2) break;

        uint8_t kind;
        uint32_t vlen;
        const uint8_t *vptr;
        if (best_src == -1) {
            kind = mcur->kind;
            vlen = mcur->val_len;
            vptr = mcur->val;
            mcur = mcur->next[0];
        } else {
            RunCursor *c = &cursors[best_src];
            kind = c->cur_hdr.kind;
            vlen = c->cur_hdr.val_len;
            vptr = c->cur_val;
            /* Copy value before advancing cursor if emitting */
            if (!have_emitted || best_key != last_key) {
                have_emitted = true;
                last_key = best_key;
                if (kind == LSM_KIND_PUT) {
                    res.count++;
                    res.hash = glorp_fnv1a64_u64(res.hash, best_key);
                    res.hash = glorp_fnv1a64_u64(res.hash, XXH64(vptr, vlen, best_key));
                }
            }
            cursor_next(eng, c);
            continue;
        }

        if (!have_emitted || best_key != last_key) {
            have_emitted = true;
            last_key = best_key;
            if (kind == LSM_KIND_PUT) {
                res.count++;
                res.hash = glorp_fnv1a64_u64(res.hash, best_key);
                res.hash = glorp_fnv1a64_u64(res.hash, XXH64(vptr, vlen, best_key));
            }
        }
    }

    if (cursors) glorp_free(cursors);
    return res;
}
