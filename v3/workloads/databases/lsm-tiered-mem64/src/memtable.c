#include "lsm.h"

/*
 * Deterministic 16-Level SkipList MemTable + XXH64-Checksummed WAL.
 * Entries are ordered by (key ASC, seqno DESC) so point lookups immediately
 * observe the newest version or tombstone for any user key.
 */

static inline int cmp_internal(uint64_t k1, uint64_t s1, uint64_t k2, uint64_t s2) {
    if (k1 < k2) return -1;
    if (k1 > k2) return 1;
    if (s1 > s2) return -1; /* newer seqno sorts first! */
    if (s1 < s2) return 1;
    return 0;
}

static uint32_t random_level(MemTable *mt) {
    uint32_t lvl = 1;
    uint64_t r = glorp_splitmix64(&mt->rng_state);
    while (lvl < LSM_SKIP_MAX_LEVEL && (r & 3u) == 0u) {
        lvl++;
        r >>= 2;
    }
    return lvl;
}

void memtable_init(MemTable *mt, uint64_t seed) {
    mt->head = (SkipNode *)glorp_calloc(1, sizeof(SkipNode));
    mt->head->level = LSM_SKIP_MAX_LEVEL;
    mt->max_level = 1;
    mt->count = 0;
    mt->approx_bytes = 0;
    mt->rng_state = seed;
    mt->wal_hash = 0xCBF29CE484222325ULL;
    mt->wal_records = 0;
}

void memtable_put(MemTable *mt, uint64_t key, uint64_t seqno, uint8_t kind,
                  const uint8_t *val, uint32_t val_len) {
    /* 1. Compute WAL record XXH64 checksum and fold into rolling WAL digest */
    WalRecordHdr hdr;
    hdr.key = key;
    hdr.seqno = seqno;
    hdr.val_len = val_len;
    hdr.kind = kind;
    hdr._pad[0] = hdr._pad[1] = hdr._pad[2] = 0;
    hdr.checksum = 0;

    uint64_t rec_h = XXH64(&hdr, offsetof(WalRecordHdr, checksum), 0x13198A2E03707344ULL);
    if (val && val_len > 0) {
        rec_h = XXH64(val, val_len, rec_h);
    }
    mt->wal_hash = glorp_fnv1a64_u64(mt->wal_hash, rec_h);
    mt->wal_records++;

    /* 2. Locate insertion splice points across skiplist levels */
    SkipNode *update[LSM_SKIP_MAX_LEVEL];
    SkipNode *x = mt->head;
    for (int lvl = (int)mt->max_level - 1; lvl >= 0; lvl--) {
        while (x->next[lvl] &&
               cmp_internal(x->next[lvl]->key, x->next[lvl]->seqno, key, seqno) < 0) {
            x = x->next[lvl];
        }
        update[lvl] = x;
    }

    uint32_t nlvl = random_level(mt);
    if (nlvl > mt->max_level) {
        for (uint32_t i = mt->max_level; i < nlvl; i++) {
            update[i] = mt->head;
        }
        mt->max_level = nlvl;
    }

    SkipNode *node = (SkipNode *)glorp_calloc(1, sizeof(SkipNode));
    node->key = key;
    node->seqno = seqno;
    node->val_len = val_len;
    node->kind = kind;
    node->level = (uint8_t)nlvl;
    if (val && val_len > 0) {
        node->val = (uint8_t *)glorp_malloc(val_len);
        memcpy(node->val, val, val_len);
    }

    for (uint32_t i = 0; i < nlvl; i++) {
        node->next[i] = update[i]->next[i];
        update[i]->next[i] = node;
    }

    mt->count++;
    mt->approx_bytes += sizeof(BlockEntryHdr) + val_len;
}

bool memtable_get(const MemTable *mt, uint64_t key, LookupResult *out, bool *is_tombstone) {
    const SkipNode *x = mt->head;
    for (int lvl = (int)mt->max_level - 1; lvl >= 0; lvl--) {
        while (x->next[lvl] && x->next[lvl]->key < key) {
            x = x->next[lvl];
        }
    }
    const SkipNode *cand = x->next[0];
    if (cand && cand->key == key) {
        if (cand->kind == LSM_KIND_TOMBSTONE) {
            *is_tombstone = true;
            out->found = false;
            out->seqno = cand->seqno;
            return true;
        }
        *is_tombstone = false;
        out->found = true;
        out->seqno = cand->seqno;
        out->val_len = cand->val_len;
        if (cand->val_len > 0) {
            memcpy(out->val, cand->val, cand->val_len);
        }
        return true;
    }
    return false;
}
