#include "mvcc.h"
#include "glorp_shim.h"

static inline void bitset_set(uint64_t *words, uint32_t bit) {
    uint32_t idx = bit & (MVCC_MAX_TX - 1u);
    words[idx >> 6] |= (1ULL << (idx & 63u));
}

static inline void bitset_clear(uint64_t *words, uint32_t bit) {
    uint32_t idx = bit & (MVCC_MAX_TX - 1u);
    words[idx >> 6] &= ~(1ULL << (idx & 63u));
}

static inline bool bitset_test_rel(const uint64_t *words, uint32_t rel_bit) {
    if (rel_bit >= MVCC_MAX_TX) return false;
    return (words[rel_bit >> 6] & (1ULL << (rel_bit & 63u))) != 0ULL;
}

static inline void bitset_set_rel(uint64_t *words, uint32_t rel_bit) {
    if (rel_bit < MVCC_MAX_TX) {
        words[rel_bit >> 6] |= (1ULL << (rel_bit & 63u));
    }
}

static inline uint8_t get_tx_state(const MvccEngine *eng, uint32_t tx_id) {
    if (tx_id == MVCC_TX_INF) return MVCC_TX_UNUSED;
    if (tx_id < eng->commit_watermark) {
        /* Anything below commit_watermark was already finalized; exact state
           for recent tx_ids is still in ring unless wrapped > MVCC_MAX_TX ago. */
        if (eng->next_tx_id - tx_id >= MVCC_MAX_TX) {
            return MVCC_TX_COMMITTED;
        }
    }
    return eng->tx_state[tx_id & (MVCC_MAX_TX - 1u)];
}

static uint32_t alloc_version(MvccEngine *eng) {
    if (eng->free_head == MVCC_TX_INF) return MVCC_TX_INF;
    uint32_t idx = eng->free_head;
    eng->free_head = eng->pool[idx].next_idx;
    eng->live_versions++;
    eng->stats.versions_alloc++;
    return idx;
}

static void free_version(MvccEngine *eng, uint32_t idx) {
    eng->pool[idx].next_idx = eng->free_head;
    eng->pool[idx].tx_begin = 0;
    eng->pool[idx].tx_end = 0;
    eng->free_head = idx;
    eng->live_versions--;
}

MvccEngine *mvcc_create(void) {
    MvccEngine *eng = (MvccEngine *)glorp_calloc(1, sizeof(MvccEngine));
    if (!eng) return NULL;
    eng->pool = (MvccVersion *)glorp_calloc(MVCC_POOL_VERSIONS, sizeof(MvccVersion));
    if (!eng->pool) {
        glorp_free(eng);
        return NULL;
    }

    eng->next_tx_id = 1u;
    eng->commit_watermark = 1u;
    for (uint32_t i = 0; i < MVCC_MAX_KEYS; i++) {
        eng->head_idx[i] = MVCC_TX_INF;
    }
    for (uint32_t i = 0; i + 1u < MVCC_POOL_VERSIONS; i++) {
        eng->pool[i].next_idx = i + 1u;
    }
    eng->pool[MVCC_POOL_VERSIONS - 1u].next_idx = MVCC_TX_INF;
    eng->free_head = 0u;
    return eng;
}

void mvcc_destroy(MvccEngine *eng) {
    if (!eng) return;
    if (eng->pool) glorp_free(eng->pool);
    glorp_free(eng);
}

static void advance_watermark(MvccEngine *eng) {
    while (eng->commit_watermark < eng->next_tx_id) {
        uint8_t st = eng->tx_state[eng->commit_watermark & (MVCC_MAX_TX - 1u)];
        if (st == MVCC_TX_COMMITTED || st == MVCC_TX_ABORTED) {
            eng->commit_watermark++;
        } else {
            break;
        }
    }
}

static bool tx_committed_in_snapshot(const MvccEngine *eng, uint32_t tx_id, const MvccSnapshot *snap) {
    if (tx_id == MVCC_TX_INF || tx_id == 0u) return false;
    if (tx_id == snap->self_tx) return true;
    uint8_t st = get_tx_state(eng, tx_id);
    if (st == MVCC_TX_ABORTED || st == MVCC_TX_UNUSED) return false;
    if (tx_id >= snap->xmax) return false;
    if (tx_id < snap->xmin) return (st == MVCC_TX_COMMITTED);
    if (bitset_test_rel(snap->active_bits, tx_id - snap->xmin)) return false;
    return (st == MVCC_TX_COMMITTED);
}

static bool is_version_visible(const MvccEngine *eng, const MvccVersion *v, const MvccSnapshot *snap) {
    if (!tx_committed_in_snapshot(eng, v->tx_begin, snap)) {
        return false;
    }
    if (v->tx_end == MVCC_TX_INF) {
        return true;
    }
    if (v->tx_end == snap->self_tx) {
        return false;
    }
    /* Visible only if deleter/updater had NOT committed in our snapshot */
    return !tx_committed_in_snapshot(eng, v->tx_end, snap);
}

int32_t mvcc_begin_tx(MvccEngine *eng) {
    int32_t slot = -1;
    for (uint32_t i = 0; i < MVCC_MAX_CONC_TX; i++) {
        if (!eng->tx_slots[i].active) {
            slot = (int32_t)i;
            break;
        }
    }
    if (slot < 0) return -1;

    uint32_t tx_id = eng->next_tx_id++;
    uint32_t slot_u = (uint32_t)slot;
    MvccTx *tx = &eng->tx_slots[slot_u];
    tx->tx_id = tx_id;
    tx->active = 1u;
    tx->undo_count = 0u;

    /* Compute xmin = commit_watermark or min active tx */
    uint32_t xmin = tx_id;
    for (uint32_t i = 0; i < MVCC_MAX_CONC_TX; i++) {
        if (i != slot_u && eng->tx_slots[i].active && eng->tx_slots[i].tx_id < xmin) {
            xmin = eng->tx_slots[i].tx_id;
        }
    }

    tx->snap.self_tx = tx_id;
    tx->snap.xmin = xmin;
    tx->snap.xmax = tx_id; /* transactions < tx_id that are committed & not active are visible */
    for (uint32_t w = 0; w < MVCC_BITSET_WORDS; w++) {
        tx->snap.active_bits[w] = 0ULL;
    }
    for (uint32_t tid = xmin; tid < tx_id; tid++) {
        uint32_t mod = tid & (MVCC_MAX_TX - 1u);
        if ((eng->active_bitset[mod >> 6] & (1ULL << (mod & 63u))) != 0ULL) {
            bitset_set_rel(tx->snap.active_bits, tid - xmin);
        }
    }

    eng->tx_state[tx_id & (MVCC_MAX_TX - 1u)] = MVCC_TX_ACTIVE;
    bitset_set(eng->active_bitset, tx_id);
    eng->stats.tx_started++;
    return slot;
}

bool mvcc_commit_tx(MvccEngine *eng, int32_t slot) {
    if (slot < 0 || (uint32_t)slot >= MVCC_MAX_CONC_TX) return false;
    MvccTx *tx = &eng->tx_slots[slot];
    if (!tx->active) return false;

    uint32_t tx_id = tx->tx_id;
    eng->tx_state[tx_id & (MVCC_MAX_TX - 1u)] = MVCC_TX_COMMITTED;
    bitset_clear(eng->active_bitset, tx_id);
    tx->active = 0u;
    tx->undo_count = 0u;
    eng->stats.tx_committed++;
    advance_watermark(eng);
    return true;
}

bool mvcc_abort_tx(MvccEngine *eng, int32_t slot) {
    if (slot < 0 || (uint32_t)slot >= MVCC_MAX_CONC_TX) return false;
    MvccTx *tx = &eng->tx_slots[slot];
    if (!tx->active) return false;

    /* Roll back undo log in reverse order */
    while (tx->undo_count > 0u) {
        tx->undo_count--;
        MvccUndoEntry *u = &tx->undo[tx->undo_count];
        if (u->old_head_idx != MVCC_TX_INF) {
            eng->pool[u->old_head_idx].tx_end = u->prev_tx_end;
        }
        /* Unlink new_ver_idx if it is still at head */
        if (eng->head_idx[u->key] == u->new_ver_idx) {
            eng->head_idx[u->key] = eng->pool[u->new_ver_idx].next_idx;
            free_version(eng, u->new_ver_idx);
            eng->stats.aborted_reclaimed++;
        }
    }

    uint32_t tx_id = tx->tx_id;
    eng->tx_state[tx_id & (MVCC_MAX_TX - 1u)] = MVCC_TX_ABORTED;
    bitset_clear(eng->active_bitset, tx_id);
    tx->active = 0u;
    eng->stats.tx_aborted++;
    advance_watermark(eng);
    return true;
}

bool mvcc_read(MvccEngine *eng, int32_t slot, uint32_t key, int64_t *out_val) {
    if (slot < 0 || (uint32_t)slot >= MVCC_MAX_CONC_TX || key >= MVCC_MAX_KEYS) return false;
    const MvccTx *tx = &eng->tx_slots[slot];
    if (!tx->active) return false;

    uint32_t cur = eng->head_idx[key];
    while (cur != MVCC_TX_INF) {
        const MvccVersion *v = &eng->pool[cur];
        if (is_version_visible(eng, v, &tx->snap)) {
            if (v->flags & MVCC_VER_TOMBSTONE) {
                eng->stats.reads_miss++;
                return false;
            }
            *out_val = v->value;
            eng->stats.reads_ok++;
            return true;
        }
        cur = v->next_idx;
    }
    eng->stats.reads_miss++;
    return false;
}

static bool write_internal(MvccEngine *eng, int32_t slot, uint32_t key, int64_t value, uint8_t flags) {
    if (slot < 0 || (uint32_t)slot >= MVCC_MAX_CONC_TX || key >= MVCC_MAX_KEYS) return false;
    MvccTx *tx = &eng->tx_slots[slot];
    if (!tx->active || tx->undo_count >= MVCC_MAX_UNDO) return false;

    uint32_t head = eng->head_idx[key];
    if (head != MVCC_TX_INF) {
        MvccVersion *hv = &eng->pool[head];
        uint8_t beg_st = get_tx_state(eng, hv->tx_begin);
        /* First-Committer-Wins: conflict if head is modified by active or invisible concurrent tx */
        if (hv->tx_begin != tx->tx_id) {
            if (beg_st == MVCC_TX_ACTIVE) {
                eng->stats.write_conflicts++;
                return false;
            }
            if (beg_st == MVCC_TX_COMMITTED && !tx_committed_in_snapshot(eng, hv->tx_begin, &tx->snap)) {
                eng->stats.write_conflicts++;
                return false;
            }
            if (hv->tx_end != MVCC_TX_INF) {
                uint8_t end_st = get_tx_state(eng, hv->tx_end);
                if (end_st == MVCC_TX_ACTIVE || end_st == MVCC_TX_COMMITTED) {
                    eng->stats.write_conflicts++;
                    return false;
                }
            }
        }
    }

    uint32_t nv_idx = alloc_version(eng);
    if (nv_idx == MVCC_TX_INF) return false;

    MvccVersion *nv = &eng->pool[nv_idx];
    nv->tx_begin = tx->tx_id;
    nv->tx_end = MVCC_TX_INF;
    nv->next_idx = head;
    nv->key = key;
    nv->value = value;
    nv->flags = flags;

    uint32_t prev_end = MVCC_TX_INF;
    if (head != MVCC_TX_INF) {
        prev_end = eng->pool[head].tx_end;
        eng->pool[head].tx_end = tx->tx_id;
    }
    eng->head_idx[key] = nv_idx;

    MvccUndoEntry *u = &tx->undo[tx->undo_count++];
    u->key = key;
    u->new_ver_idx = nv_idx;
    u->old_head_idx = head;
    u->prev_tx_end = prev_end;
    return true;
}

bool mvcc_write(MvccEngine *eng, int32_t slot, uint32_t key, int64_t value) {
    return write_internal(eng, slot, key, value, 0u);
}

bool mvcc_delete(MvccEngine *eng, int32_t slot, uint32_t key) {
    return write_internal(eng, slot, key, 0, MVCC_VER_TOMBSTONE);
}

uint32_t mvcc_oldest_active_xmin(const MvccEngine *eng) {
    uint32_t horizon = eng->commit_watermark;
    for (uint32_t i = 0; i < MVCC_MAX_CONC_TX; i++) {
        if (eng->tx_slots[i].active) {
            if (eng->tx_slots[i].snap.xmin < horizon) {
                horizon = eng->tx_slots[i].snap.xmin;
            }
            if (eng->tx_slots[i].tx_id < horizon) {
                horizon = eng->tx_slots[i].tx_id;
            }
        }
    }
    return horizon;
}

uint32_t mvcc_gc_collect(MvccEngine *eng) {
    uint32_t horizon = mvcc_oldest_active_xmin(eng);
    uint32_t reclaimed = 0u;
    eng->stats.gc_runs++;

    for (uint32_t k = 0; k < MVCC_MAX_KEYS; k++) {
        uint32_t *prev_link = &eng->head_idx[k];
        uint32_t cur = *prev_link;
        bool found_horizon_anchor = false;

        while (cur != MVCC_TX_INF) {
            uint32_t nxt = eng->pool[cur].next_idx;
            uint8_t st = get_tx_state(eng, eng->pool[cur].tx_begin);

            if (st == MVCC_TX_ABORTED) {
                *prev_link = nxt;
                free_version(eng, cur);
                reclaimed++;
                eng->stats.aborted_reclaimed++;
                cur = nxt;
                continue;
            }

            if (found_horizon_anchor) {
                /* Everything older than the committed anchor < horizon is invisible to all snapshots */
                *prev_link = nxt;
                free_version(eng, cur);
                reclaimed++;
                eng->stats.versions_reclaimed++;
                cur = nxt;
                continue;
            }

            if (st == MVCC_TX_COMMITTED && eng->pool[cur].tx_begin < horizon) {
                if ((eng->pool[cur].flags & MVCC_VER_TOMBSTONE) != 0u) {
                    /* Committed tombstone older than horizon: this version AND all older ones are dead */
                    *prev_link = nxt;
                    free_version(eng, cur);
                    reclaimed++;
                    eng->stats.versions_reclaimed++;
                    found_horizon_anchor = true;
                    cur = nxt;
                    continue;
                }
                found_horizon_anchor = true;
            }

            prev_link = &eng->pool[cur].next_idx;
            cur = nxt;
        }
    }

    return reclaimed;
}
