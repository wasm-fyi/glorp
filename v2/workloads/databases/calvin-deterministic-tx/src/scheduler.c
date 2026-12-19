#include "calvin.h"
#include <string.h>
#include <wasm_simd128.h>
#include "xxhash.h"

static void add_tx_lock(TxEntry *tx, uint32_t key, LockMode mode) {
    for (uint32_t i = 0; i < tx->num_locks; i++) {
        if (tx->locks[i].key == key) {
            if (mode == LOCK_X) tx->locks[i].mode = LOCK_X;
            return;
        }
    }
    if (tx->num_locks < MAX_TX_LOCKS) {
        tx->locks[tx->num_locks].key = key;
        tx->locks[tx->num_locks].mode = mode;
        tx->num_locks++;
    }
}

void calvin_db_init(CalvinDb *db, uint64_t seed) {
    memset(db, 0, sizeof(*db));
    uint64_t rng = seed;
    for (uint32_t i = 0; i < NUM_RECORDS; i++) {
        db->records[i].balance = 10000LL + (int64_t)(glorp_splitmix64(&rng) & 0xFFFu);
        db->records[i].version = 1;
        db->records[i].last_tx_seq = 0;
        db->records[i].flags = i & (NUM_PARTITIONS - 1u);
    }
}

void calvin_generate_epoch(uint32_t epoch_id, TxEntry *batch, uint32_t count, uint64_t *rng) {
    for (uint32_t i = 0; i < count; i++) {
        TxEntry *tx = &batch[i];
        memset(tx, 0, sizeof(*tx));
        tx->seq_id = (epoch_id << 16) | i;

        uint64_t r = glorp_splitmix64(rng);
        uint32_t kind_sel = (uint32_t)(r % 10u);
        if (kind_sel < 5u) {
            /* Cross-partition balance transfer */
            tx->type = TX_TRANSFER;
            uint32_t k1 = (uint32_t)((r >> 8) % NUM_RECORDS);
            uint32_t k2 = (uint32_t)((r >> 20) % NUM_RECORDS);
            /* Skew 30% onto hot accounts 0..31 to create rich OLL contention chains */
            if ((i & 3u) == 0u) k1 &= 31u;
            if (k2 == k1) k2 = (k1 + 1u) & (NUM_RECORDS - 1u);
            tx->src_key = k1;
            tx->dst_key = k2;
            tx->arg0 = (int64_t)(1u + ((r >> 32) & 0x3Fu));
            add_tx_lock(tx, k1, LOCK_X);
            add_tx_lock(tx, k2, LOCK_X);
        } else if (kind_sel < 8u) {
            /* Read-modify-write multi-key settlement: reads 2 accounts, updates 1 */
            tx->type = TX_RMW_MULTI;
            uint32_t r0 = (uint32_t)((r >> 8) % NUM_RECORDS);
            uint32_t r1 = (uint32_t)((r >> 20) % NUM_RECORDS);
            uint32_t w0 = (uint32_t)((r >> 32) % NUM_RECORDS);
            if ((i % 5u) == 0u) w0 &= 15u;
            tx->src_key = r0;
            tx->dst_key = r1;
            tx->arg0 = (int64_t)w0;
            add_tx_lock(tx, r0, LOCK_S);
            add_tx_lock(tx, r1, LOCK_S);
            add_tx_lock(tx, w0, LOCK_X);
        } else {
            /* Read-only 4-key consistent snapshot audit */
            tx->type = TX_READ_AUDIT;
            uint32_t base = (uint32_t)((r >> 12) & (NUM_RECORDS - 4u));
            tx->src_key = base;
            for (uint32_t j = 0; j < 4; j++) {
                add_tx_lock(tx, (base + j) & (NUM_RECORDS - 1u), LOCK_S);
            }
        }
    }
}

static void execute_tx(CalvinDb *db, TxEntry *tx) {
    if (tx->type == TX_TRANSFER) {
        DbRecord *s = &db->records[tx->src_key];
        DbRecord *d = &db->records[tx->dst_key];
        int64_t amt = tx->arg0;
        if (s->balance >= amt) {
            s->balance -= amt;
            d->balance += amt;
            s->version++;
            d->version++;
            s->last_tx_seq = tx->seq_id;
            d->last_tx_seq = tx->seq_id;
        }
    } else if (tx->type == TX_RMW_MULTI) {
        int64_t v0 = db->records[tx->src_key].balance;
        int64_t v1 = db->records[tx->dst_key].balance;
        uint32_t w = (uint32_t)tx->arg0;
        int64_t delta = (v0 ^ v1) & 0x1F;
        /* Update w's version & audit digest while preserving global balance conservation */
        db->audit_digest = glorp_fnv1a64_u64(db->audit_digest, (uint64_t)(v0 + v1 + delta));
        db->records[w].version++;
        db->records[w].last_tx_seq = tx->seq_id;
    } else {
        int64_t sum = 0;
        for (uint32_t j = 0; j < tx->num_locks; j++) {
            sum += db->records[tx->locks[j].key].balance;
        }
        tx->audit_sum = sum;
        db->audit_digest = glorp_fnv1a64_u64(db->audit_digest, (uint64_t)sum);
    }
    db->total_tx_executed++;
}

static uint32_t g_ready_q[EPOCH_BATCH_SIZE * 2];

void calvin_run_epoch(CalvinDb *db, DeterministicLockTable *lt, TxEntry *batch,
                      uint32_t count, bool reverse_dispatch) {
    lock_table_reset(lt);
    lock_table_enqueue_batch(lt, batch, count);

    uint32_t head = 0;
    uint32_t tail = 0;
    for (uint32_t i = 0; i < count; i++) {
        if (batch[i].status == TX_READY) {
            g_ready_q[tail++] = i;
        }
    }

    uint32_t done_count = 0;
    while (head < tail) {
        uint32_t ti;
        if (reverse_dispatch) {
            ti = g_ready_q[--tail];
        } else {
            ti = g_ready_q[head++];
        }
        TxEntry *tx = &batch[ti];
        if (tx->status != TX_READY) continue;
        execute_tx(db, tx);
        tx->status = TX_DONE;
        done_count++;
        lock_table_release_tx(lt, batch, ti, g_ready_q, &tail);
    }
    if (lt->exclusive_blocks > db->max_oll_depth) {
        db->max_oll_depth = lt->exclusive_blocks;
    }
    db->total_aborts_avoided += done_count;
}

uint64_t calvin_db_digest(const CalvinDb *db) {
    /* XXH64 over deterministic records array (excluding schedule-sensitive audit order if needed) */
    return XXH64(db->records, sizeof(db->records), 0x517cc1b727220a95ULL);
}

int64_t calvin_db_total_balance(const CalvinDb *db) {
    v128_t acc = wasm_i64x2_splat(0);
    for (uint32_t i = 0; i < NUM_RECORDS; i += 2) {
        v128_t v = wasm_i64x2_make(db->records[i].balance, db->records[i + 1].balance);
        acc = wasm_i64x2_add(acc, v);
    }
    return wasm_i64x2_extract_lane(acc, 0) + wasm_i64x2_extract_lane(acc, 1);
}
