#include "calvin.h"
#include <string.h>
#include <wasm_simd128.h>
#include "xxhash.h"

static uint32_t hash_key_bucket(uint32_t key) {
    uint32_t h = XXH32(&key, sizeof(key), 0x9e3779b9u);
    return h & (LOCK_BUCKETS - 1u);
}

/* SIMD128 4-way key comparison in lock-table bucket */
static int32_t find_or_alloc_slot_simd(DeterministicLockTable *lt, uint32_t bucket_idx, uint32_t key) {
    LockBucket *b = &lt->buckets[bucket_idx];
    lt->simd_probes++;

    v128_t kvec = wasm_v128_load(b->keys);
    v128_t tvec = wasm_u32x4_splat(key);
    v128_t eq = wasm_i32x4_eq(kvec, tvec);
    uint32_t match_mask = (uint32_t)wasm_i32x4_bitmask(eq) & (uint32_t)b->occupied;
    if (match_mask != 0) {
        return (int32_t)__builtin_ctz(match_mask);
    }

    uint32_t free_mask = (~(uint32_t)b->occupied) & 0x0Fu;
    if (free_mask != 0) {
        int32_t slot = (int32_t)__builtin_ctz(free_mask);
        b->keys[slot] = key;
        b->heads[slot] = -1;
        b->tails[slot] = -1;
        b->occupied |= (uint8_t)(1u << slot);
        return slot;
    }

    /* Linear probe fallback across buckets if 4-way bucket is full */
    for (uint32_t step = 1; step < LOCK_BUCKETS; step++) {
        uint32_t bi = (bucket_idx + step) & (LOCK_BUCKETS - 1u);
        LockBucket *nb = &lt->buckets[bi];
        v128_t nk = wasm_v128_load(nb->keys);
        v128_t neq = wasm_i32x4_eq(nk, tvec);
        uint32_t mm = (uint32_t)wasm_i32x4_bitmask(neq) & (uint32_t)nb->occupied;
        if (mm != 0) {
            return (int32_t)((bi << 2) | (uint32_t)__builtin_ctz(mm));
        }
        uint32_t fm = (~(uint32_t)nb->occupied) & 0x0Fu;
        if (fm != 0) {
            int32_t slot = (int32_t)__builtin_ctz(fm);
            nb->keys[slot] = key;
            nb->heads[slot] = -1;
            nb->tails[slot] = -1;
            nb->occupied |= (uint8_t)(1u << slot);
            return (int32_t)((bi << 2) | (uint32_t)slot);
        }
    }
    return -1;
}

static int32_t find_slot_packed(DeterministicLockTable *lt, uint32_t key) {
    uint32_t bidx = hash_key_bucket(key);
    int32_t res = find_or_alloc_slot_simd(lt, bidx, key);
    if (res >= 0 && res < BUCKET_WAYS) {
        return (int32_t)((bidx << 2) | (uint32_t)res);
    }
    return res;
}

void lock_table_reset(DeterministicLockTable *lt) {
    memset(lt, 0, sizeof(*lt));
    for (uint32_t b = 0; b < LOCK_BUCKETS; b++) {
        for (uint32_t s = 0; s < BUCKET_WAYS; s++) {
            lt->buckets[b].heads[s] = -1;
            lt->buckets[b].tails[s] = -1;
        }
    }
}

void lock_table_enqueue_batch(DeterministicLockTable *lt, TxEntry *batch, uint32_t count) {
    /* Deterministic OLL acquisition strictly in sequence order 0..count-1 */
    for (uint32_t ti = 0; ti < count; ti++) {
        TxEntry *tx = &batch[ti];
        tx->waits = 0;
        tx->status = TX_PENDING;

        for (uint32_t li = 0; li < tx->num_locks; li++) {
            uint32_t key = tx->locks[li].key;
            LockMode mode = tx->locks[li].mode;

            int32_t packed = find_slot_packed(lt, key);
            uint32_t bidx = (uint32_t)packed >> 2;
            uint32_t slot = (uint32_t)packed & 3u;
            LockBucket *b = &lt->buckets[bidx];

            int32_t req_id = (int32_t)lt->req_count++;
            LockReqNode *rn = &lt->reqs[req_id];
            rn->tx_idx = ti;
            rn->bucket_slot = (uint32_t)packed;
            rn->key_idx = (uint16_t)li;
            rn->mode = (uint8_t)mode;
            rn->granted = 0;
            rn->next = -1;
            rn->prev = b->tails[slot];

            if (b->heads[slot] < 0) {
                /* Empty OLL: immediately grant! */
                b->heads[slot] = req_id;
                b->tails[slot] = req_id;
                rn->granted = 1;
            } else {
                int32_t tail_id = b->tails[slot];
                lt->reqs[tail_id].next = req_id;
                b->tails[slot] = req_id;

                /* Coalesce shared reader if ALL predecessors at head are granted LOCK_S */
                if (mode == LOCK_S && lt->reqs[tail_id].granted && lt->reqs[tail_id].mode == LOCK_S) {
                    rn->granted = 1;
                    lt->shared_coalesced++;
                } else {
                    tx->waits++;
                    lt->exclusive_blocks++;
                }
            }
        }
        if (tx->waits == 0) {
            tx->status = TX_READY;
        }
    }
}

void lock_table_release_tx(DeterministicLockTable *lt, TxEntry *batch, uint32_t tx_idx,
                           uint32_t *ready_queue, uint32_t *ready_tail) {
    /* Scan requests belonging to tx_idx (or walk slots via tx's lock keys) */
    TxEntry *tx = &batch[tx_idx];
    for (uint32_t li = 0; li < tx->num_locks; li++) {
        uint32_t key = tx->locks[li].key;
        int32_t packed = find_slot_packed(lt, key);
        uint32_t bidx = (uint32_t)packed >> 2;
        uint32_t slot = (uint32_t)packed & 3u;
        LockBucket *b = &lt->buckets[bidx];

        /* Find and unlink this tx's request in the slot's OLL */
        int32_t cur = b->heads[slot];
        while (cur >= 0) {
            LockReqNode *rn = &lt->reqs[cur];
            if (rn->tx_idx == tx_idx && rn->key_idx == (uint16_t)li) {
                int32_t prev = rn->prev;
                int32_t next = rn->next;
                if (prev >= 0) {
                    lt->reqs[prev].next = next;
                } else {
                    b->heads[slot] = next;
                }
                if (next >= 0) {
                    lt->reqs[next].prev = prev;
                } else {
                    b->tails[slot] = prev;
                }
                break;
            }
            cur = rn->next;
        }

        /* Grant newly unblocked head requests in FIFO OLL order */
        int32_t h = b->heads[slot];
        if (h >= 0 && !lt->reqs[h].granted) {
            LockReqNode *hn = &lt->reqs[h];
            hn->granted = 1;
            TxEntry *wtx = &batch[hn->tx_idx];
            if (wtx->waits > 0) {
                wtx->waits--;
                if (wtx->waits == 0 && wtx->status == TX_PENDING) {
                    wtx->status = TX_READY;
                    ready_queue[(*ready_tail)++] = hn->tx_idx;
                }
            }
            /* If new head is LOCK_S, coalesce all contiguous waiting LOCK_S behind it */
            if (hn->mode == LOCK_S) {
                int32_t nxt = hn->next;
                while (nxt >= 0 && lt->reqs[nxt].mode == LOCK_S) {
                    LockReqNode *sn = &lt->reqs[nxt];
                    if (!sn->granted) {
                        sn->granted = 1;
                        lt->shared_coalesced++;
                        TxEntry *stx = &batch[sn->tx_idx];
                        if (stx->waits > 0) {
                            stx->waits--;
                            if (stx->waits == 0 && stx->status == TX_PENDING) {
                                stx->status = TX_READY;
                                ready_queue[(*ready_tail)++] = sn->tx_idx;
                            }
                        }
                    }
                    nxt = sn->next;
                }
            }
        }
    }
}
