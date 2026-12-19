#include "wisckey.h"

static void bloom_clear(uint64_t bloom[BLOOM_WORDS]) {
    memset(bloom, 0, sizeof(uint64_t) * BLOOM_WORDS);
}

static void bloom_add(uint64_t bloom[BLOOM_WORDS], const WiscKey *k) {
    uint64_t h = wisc_key_hash(k);
    uint32_t h1 = (uint32_t)h;
    uint32_t h2 = (uint32_t)(h >> 32) | 1u;
    for (uint32_t i = 0; i < 4; i++) {
        uint32_t bit = (h1 + i * h2) & 1023u;
        bloom[bit >> 6] |= (1ULL << (bit & 63u));
    }
}

static bool bloom_may_contain(const uint64_t bloom[BLOOM_WORDS], const WiscKey *k) {
    uint64_t h = wisc_key_hash(k);
    uint32_t h1 = (uint32_t)h;
    uint32_t h2 = (uint32_t)(h >> 32) | 1u;
    for (uint32_t i = 0; i < 4; i++) {
        uint32_t bit = (h1 + i * h2) & 1023u;
        if ((bloom[bit >> 6] & (1ULL << (bit & 63u))) == 0) return false;
    }
    return true;
}

static void finalize_run(SstRun *run) {
    bloom_clear(run->bloom);
    if (run->count == 0) return;
    run->min_key = run->entries[0].key;
    run->max_key = run->entries[run->count - 1].key;
    for (uint32_t i = 0; i < run->count; i++) {
        bloom_add(run->bloom, &run->entries[i].key);
    }
}

static int run_find(const SstRun *run, const WiscKey *key) {
    if (run->count == 0) return -1;
    if (wisc_key_cmp(key, &run->min_key) < 0 || wisc_key_cmp(key, &run->max_key) > 0) return -1;
    if (!bloom_may_contain(run->bloom, key)) return -1;

    uint32_t lo = 0, hi = run->count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        int c = wisc_key_cmp(&run->entries[mid].key, key);
        if (c == 0) return (int)mid;
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }
    return -1;
}

static int run_lower_bound(const SstRun *run, const WiscKey *key) {
    uint32_t lo = 0, hi = run->count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        if (wisc_key_cmp(&run->entries[mid].key, key) < 0) lo = mid + 1;
        else hi = mid;
    }
    return (int)lo;
}

static void merge_two_runs(const SstRun *a, const SstRun *b, LsmEntry *dst, uint32_t *out_count, bool drop_tombstones) {
    uint32_t ia = 0, ib = 0, k = 0;
    while (ia < a->count && ib < b->count) {
        int cmp = wisc_key_cmp(&a->entries[ia].key, &b->entries[ib].key);
        if (cmp < 0) {
            if (!drop_tombstones || !a->entries[ia].tombstone) dst[k++] = a->entries[ia];
            ia++;
        } else if (cmp > 0) {
            if (!drop_tombstones || !b->entries[ib].tombstone) dst[k++] = b->entries[ib];
            ib++;
        } else {
            /* Keep higher sequence number */
            const LsmEntry *pick = (a->entries[ia].seq >= b->entries[ib].seq) ? &a->entries[ia] : &b->entries[ib];
            if (!drop_tombstones || !pick->tombstone) dst[k++] = *pick;
            ia++;
            ib++;
        }
    }
    while (ia < a->count) {
        if (!drop_tombstones || !a->entries[ia].tombstone) dst[k++] = a->entries[ia];
        ia++;
    }
    while (ib < b->count) {
        if (!drop_tombstones || !b->entries[ib].tombstone) dst[k++] = b->entries[ib];
        ib++;
    }
    *out_count = k;
}

static void compact_l1_to_l2(WiscDb *db) {
    if (db->l1_count == 0) return;
    uint32_t cap = db->l2.count;
    for (uint32_t i = 0; i < db->l1_count; i++) cap += db->l1[i].count;

    LsmEntry *cur = (LsmEntry *)glorp_malloc(cap * sizeof(LsmEntry));
    uint32_t cur_n = db->l2.count;
    if (cur_n > 0) memcpy(cur, db->l2.entries, cur_n * sizeof(LsmEntry));

    LsmEntry *tmp = (LsmEntry *)glorp_malloc(cap * sizeof(LsmEntry));
    for (uint32_t i = 0; i < db->l1_count; i++) {
        SstRun cur_run;
        cur_run.entries = cur;
        cur_run.count = cur_n;
        uint32_t out_n = 0;
        bool is_last = (i + 1 == db->l1_count);
        merge_two_runs(&db->l1[i], &cur_run, tmp, &out_n, is_last);
        memcpy(cur, tmp, out_n * sizeof(LsmEntry));
        cur_n = out_n;
        db->l1[i].count = 0;
    }

    db->l2.entries = cur;
    db->l2.count = cur_n;
    finalize_run(&db->l2);
    db->l1_count = 0;
    db->compactions++;
}

static void compact_l0_to_l1(WiscDb *db) {
    if (db->l0_count == 0) return;
    if (db->l1_count >= L1_MAX_RUNS) {
        compact_l1_to_l2(db);
    }

    uint32_t cap = 0;
    for (uint32_t i = 0; i < db->l0_count; i++) cap += db->l0[i].count;

    LsmEntry *cur = (LsmEntry *)glorp_malloc(cap * sizeof(LsmEntry));
    uint32_t cur_n = 0;
    LsmEntry *tmp = (LsmEntry *)glorp_malloc(cap * sizeof(LsmEntry));

    for (uint32_t i = 0; i < db->l0_count; i++) {
        SstRun cur_run;
        cur_run.entries = cur;
        cur_run.count = cur_n;
        uint32_t out_n = 0;
        merge_two_runs(&db->l0[i], &cur_run, tmp, &out_n, false);
        memcpy(cur, tmp, out_n * sizeof(LsmEntry));
        cur_n = out_n;
        db->l0[i].count = 0;
    }

    SstRun *dst = &db->l1[db->l1_count++];
    dst->entries = cur;
    dst->count = cur_n;
    finalize_run(dst);
    db->l0_count = 0;
    db->compactions++;
}

static void flush_memtable(WiscDb *db) {
    if (db->mem_count == 0) return;
    if (db->l0_count >= L0_MAX_RUNS) {
        compact_l0_to_l1(db);
    }
    SstRun *run = &db->l0[db->l0_count++];
    run->entries = (LsmEntry *)glorp_malloc(db->mem_count * sizeof(LsmEntry));
    run->count = db->mem_count;
    memcpy(run->entries, db->mem, db->mem_count * sizeof(LsmEntry));
    finalize_run(run);
    db->mem_count = 0;
}

void wisc_lsm_insert_entry(WiscDb *db, const LsmEntry *ent) {
    /* Binary search memtable (kept sorted) */
    uint32_t lo = 0, hi = db->mem_count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        int c = wisc_key_cmp(&db->mem[mid].key, &ent->key);
        if (c == 0) {
            if (ent->seq >= db->mem[mid].seq) {
                db->mem[mid] = *ent;
            }
            return;
        }
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }

    if (db->mem_count >= MEMTABLE_CAP) {
        flush_memtable(db);
        lo = 0;
    }
    if (lo < db->mem_count) {
        memmove(&db->mem[lo + 1], &db->mem[lo], (db->mem_count - lo) * sizeof(LsmEntry));
    }
    db->mem[lo] = *ent;
    db->mem_count++;
}

void wisc_db_init(WiscDb *db) {
    memset(db, 0, sizeof(*db));
    vlog_init(&db->vlog);
}

void wisc_db_put(WiscDb *db, const WiscKey *key, const uint8_t *val, uint32_t val_len) {
    uint64_t seq = ++db->next_seq;
    uint64_t vaddr = vlog_append(&db->vlog, key, val, val_len, seq, db);
    LsmEntry ent;
    ent.key = *key;
    ent.vaddr = vaddr;
    ent.seq = seq;
    ent.val_len = val_len;
    ent.tombstone = 0;
    wisc_lsm_insert_entry(db, &ent);
}

void wisc_db_del(WiscDb *db, const WiscKey *key) {
    uint64_t seq = ++db->next_seq;
    LsmEntry ent;
    ent.key = *key;
    ent.vaddr = 0;
    ent.seq = seq;
    ent.val_len = 0;
    ent.tombstone = 1;
    wisc_lsm_insert_entry(db, &ent);
}

bool wisc_db_get_meta(const WiscDb *db, const WiscKey *key, LsmEntry *out) {
    /* 1. MemTable */
    uint32_t lo = 0, hi = db->mem_count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        int c = wisc_key_cmp(&db->mem[mid].key, key);
        if (c == 0) {
            *out = db->mem[mid];
            return true;
        }
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }

    /* 2. L0 (newest to oldest) */
    for (int i = (int)db->l0_count - 1; i >= 0; i--) {
        int idx = run_find(&db->l0[i], key);
        if (idx >= 0) {
            *out = db->l0[i].entries[idx];
            return true;
        }
    }

    /* 3. L1 (newest to oldest) */
    for (int i = (int)db->l1_count - 1; i >= 0; i--) {
        int idx = run_find(&db->l1[i], key);
        if (idx >= 0) {
            *out = db->l1[i].entries[idx];
            return true;
        }
    }

    /* 4. L2 */
    int idx = run_find(&db->l2, key);
    if (idx >= 0) {
        *out = db->l2.entries[idx];
        return true;
    }
    return false;
}

bool wisc_db_get(const WiscDb *db, const WiscKey *key, uint8_t *out_val, uint32_t *out_len) {
    LsmEntry meta;
    if (!wisc_db_get_meta(db, key, &meta) || meta.tombstone) return false;
    if (!vlog_read(&db->vlog, meta.vaddr, key, meta.val_len, out_val)) return false;
    *out_len = meta.val_len;
    return true;
}

uint64_t wisc_db_range_checksum(const WiscDb *db, const WiscKey *lo, const WiscKey *hi) {
    uint64_t h = glorp_fnv1a64_init();
    uint8_t val_buf[1024];

    /* Scan L2 keys in [lo, hi], verifying latest status via wisc_db_get */
    int start = run_lower_bound(&db->l2, lo);
    uint32_t count = 0;
    for (uint32_t i = (uint32_t)start; i < db->l2.count; i++) {
        const WiscKey *k = &db->l2.entries[i].key;
        if (wisc_key_cmp(k, hi) > 0) break;
        uint32_t vlen = 0;
        if (wisc_db_get(db, k, val_buf, &vlen)) {
            h = glorp_fnv1a64_bytes(h, k->bytes, WISC_KEY_BYTES);
            h = glorp_fnv1a64_u64(h, XXH64(val_buf, vlen, 0x12345678ULL));
            count++;
        }
    }
    h = glorp_fnv1a64_u64(h, count);
    return h;
}
