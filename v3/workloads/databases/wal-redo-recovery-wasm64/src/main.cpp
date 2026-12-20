#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "wal_types.hpp"
#include "page_store.hpp"
#include "wal_log.hpp"
#include "aries_recovery.hpp"

using namespace wal;

static uint8_t g_oracle_buf[NUM_PAGES * sizeof(SlottedPage)];

namespace {

struct LiveTx {
    TxId id;
    Lsn last_lsn;
    Lsn undo_next;
    bool active;
    bool will_commit;
    bool will_abort_before_crash;
    uint32_t ops_done;
};

struct SlotLock {
    TxId owner;
};

void build_payload(uint8_t *buf, uint16_t len, uint64_t seed) {
    uint64_t s = seed;
    for (uint16_t i = 0; i < len; ++i) {
        if ((i & 7) == 0) s = glorp_splitmix64(&s);
        buf[i] = static_cast<uint8_t>((s >> ((i & 7) * 8)) & 0xffu);
    }
}

bool acquire_slot(SlotLock locks[NUM_PAGES][MAX_SLOTS], PageId pid, uint16_t slot, TxId tx_id) {
    if (locks[pid][slot].owner == 0 || locks[pid][slot].owner == tx_id) {
        locks[pid][slot].owner = tx_id;
        return true;
    }
    return false;
}

void release_tx_locks(SlotLock locks[NUM_PAGES][MAX_SLOTS], TxId tx_id) {
    for (uint32_t p = 0; p < NUM_PAGES; ++p) {
        for (uint32_t s = 0; s < MAX_SLOTS; ++s) {
            if (locks[p][s].owner == tx_id) {
                locks[p][s].owner = 0;
            }
        }
    }
}

struct RecordedOp {
    TxId tx_id;
    RecordType type;
    PageId page_id;
    uint16_t slot_id;
    uint16_t len;
    uint8_t data[MAX_PAYLOAD];
};

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    PageStore store;
    store.init();

    WalLog log;
    log.init();

    PageStore oracle;
    oracle.disk_pages = reinterpret_cast<SlottedPage *>(g_oracle_buf);
    oracle.buf_pages = oracle.disk_pages;
    oracle.dirty = static_cast<bool *>(glorp_calloc(NUM_PAGES, sizeof(bool)));
    oracle.buf_rec_lsn = static_cast<Lsn *>(glorp_calloc(NUM_PAGES, sizeof(Lsn)));
    oracle.reset_pages();

    auto *locks = static_cast<SlotLock (*)[MAX_SLOTS]>(glorp_calloc(NUM_PAGES, sizeof(SlotLock) * MAX_SLOTS));
    auto *history = static_cast<RecordedOp *>(glorp_calloc(2048, sizeof(RecordedOp)));
    uint32_t history_count = 0;
    bool committed_tx[64] = {};

    static constexpr uint32_t NUM_TX = 40;
    LiveTx txs[NUM_TX];
    uint64_t rng = 0x243F6A8885A308D3ULL;

    for (uint32_t i = 0; i < NUM_TX; ++i) {
        txs[i].id = i + 1;
        txs[i].last_lsn = INVALID_LSN;
        txs[i].undo_next = INVALID_LSN;
        txs[i].active = false;
        txs[i].ops_done = 0;
        // 28 commit, 5 explicit abort before crash, 7 active losers at crash
        if (i < 28) {
            txs[i].will_commit = true;
            txs[i].will_abort_before_crash = false;
        } else if (i < 33) {
            txs[i].will_commit = false;
            txs[i].will_abort_before_crash = true;
        } else {
            txs[i].will_commit = false;
            txs[i].will_abort_before_crash = false;
        }
    }

    // Seed initial committed baseline tuples across pages
    for (uint32_t p = 0; p < 32; ++p) {
        TxId seed_tx = 60;
        Lsn l0 = log.append_record(RecordType::BEGIN, seed_tx, INVALID_LSN, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
        Lsn prev = l0;
        for (uint16_t s = 0; s < 4; ++s) {
            uint8_t img[24];
            build_payload(img, 24, (uint64_t(p) << 16) ^ s ^ 0xA5A5u);
            Lsn lsn = log.append_record(RecordType::INSERT, seed_tx, prev, prev, p, s, nullptr, 0, img, 24);
            store.apply_insert(false, p, s, img, 24, lsn);
            oracle.apply_insert(true, p, s, img, 24, lsn);
            prev = lsn;
        }
        Lsn lc = log.append_record(RecordType::COMMIT, seed_tx, prev, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
        log.append_record(RecordType::END, seed_tx, lc, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
    }
    store.flush_all();

    // Interleaved multi-transaction workload
    uint32_t step = 0;
    uint32_t ckpt_trigger = 110;
    for (uint32_t round = 0; round < 320; ++round) {
        uint32_t ti = (round * 7 + (glorp_splitmix64(&rng) & 7u)) % NUM_TX;
        LiveTx &tx = txs[ti];

        if (!tx.active) {
            if (tx.ops_done > 0) continue; // already finished
            tx.active = true;
            tx.last_lsn = log.append_record(RecordType::BEGIN, tx.id, INVALID_LSN, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            tx.undo_next = INVALID_LSN;
        }

        // Perform an operation
        PageId pid = static_cast<PageId>(glorp_splitmix64(&rng) % NUM_PAGES);
        uint16_t slot = static_cast<uint16_t>(glorp_splitmix64(&rng) % MAX_SLOTS);
        if (acquire_slot(locks, pid, slot, tx.id)) {
            uint8_t old_img[MAX_PAYLOAD];
            uint16_t old_len = 0;
            store.read_slot(false, pid, slot, old_img, old_len);

            uint8_t new_img[MAX_PAYLOAD];
            uint16_t new_len = static_cast<uint16_t>(12u + (glorp_splitmix64(&rng) % 20u));
            build_payload(new_img, new_len, glorp_splitmix64(&rng));

            RecordType rtype;
            if (old_len == 0) {
                rtype = RecordType::INSERT;
                Lsn lsn = log.append_record(rtype, tx.id, tx.last_lsn, tx.last_lsn, pid, slot, nullptr, 0, new_img, new_len);
                store.apply_insert(false, pid, slot, new_img, new_len, lsn);
                tx.last_lsn = lsn;
                tx.undo_next = lsn;
            } else if ((glorp_splitmix64(&rng) & 3u) == 0u) {
                rtype = RecordType::DELETE_REC;
                Lsn lsn = log.append_record(rtype, tx.id, tx.last_lsn, tx.last_lsn, pid, slot, old_img, old_len, nullptr, 0);
                store.apply_delete(false, pid, slot, lsn);
                tx.last_lsn = lsn;
                tx.undo_next = lsn;
                new_len = 0;
            } else {
                rtype = RecordType::UPDATE;
                Lsn lsn = log.append_record(rtype, tx.id, tx.last_lsn, tx.last_lsn, pid, slot, old_img, old_len, new_img, new_len);
                store.apply_update(false, pid, slot, new_img, new_len, lsn);
                tx.last_lsn = lsn;
                tx.undo_next = lsn;
            }

            if (history_count < 2048) {
                RecordedOp &op = history[history_count++];
                op.tx_id = tx.id;
                op.type = rtype;
                op.page_id = pid;
                op.slot_id = slot;
                op.len = new_len;
                for (uint16_t k = 0; k < new_len; ++k) op.data[k] = new_img[k];
            }
            tx.ops_done++;
        }

        // Periodic steal / selective dirty-page flush
        if ((round & 3u) == 0u) {
            PageId flush_pid = static_cast<PageId>((round * 13u) % NUM_PAGES);
            if (store.dirty[flush_pid]) {
                store.flush_page(flush_pid);
            }
        }

        // Fuzzy checkpoint in the middle of execution
        if (step == ckpt_trigger) {
            Lsn ckpt_lsn = log.append_record(RecordType::BEGIN_CKPT, 0, INVALID_LSN, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            TxEntry snap_tx[MAX_CKPT_TX];
            uint32_t n_snap_tx = 0;
            for (uint32_t k = 0; k < NUM_TX; ++k) {
                if (txs[k].active) {
                    snap_tx[n_snap_tx++] = TxEntry{txs[k].id, TxStatus::RUNNING, txs[k].last_lsn, txs[k].undo_next};
                }
            }
            DirtyPageEntry snap_dpt[MAX_CKPT_DPT];
            uint32_t n_snap_dpt = 0;
            for (uint32_t p = 0; p < NUM_PAGES; ++p) {
                if (store.dirty[p]) {
                    snap_dpt[n_snap_dpt++] = DirtyPageEntry{p, store.buf_rec_lsn[p]};
                }
            }
            log.append_end_ckpt(snap_tx, n_snap_tx, snap_dpt, n_snap_dpt);
            log.master_ckpt_lsn = ckpt_lsn;
        }
        step++;

        // Commit or abort completed transactions
        if (tx.will_commit && tx.ops_done >= 5) {
            Lsn lc = log.append_record(RecordType::COMMIT, tx.id, tx.last_lsn, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            // Leave a couple of committed txs without END to test Analysis END emission
            if (tx.id % 5 != 0) {
                log.append_record(RecordType::END, tx.id, lc, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            }
            committed_tx[tx.id] = true;
            release_tx_locks(locks, tx.id);
            tx.active = false;
        } else if (tx.will_abort_before_crash && tx.ops_done >= 4) {
            Lsn ab_lsn = log.append_record(RecordType::ABORT, tx.id, tx.last_lsn, tx.undo_next, 0, 0, nullptr, 0, nullptr, 0);
            Lsn cur_undo = tx.undo_next;
            Lsn last = ab_lsn;
            // Roll back all ops of this explicitly aborted transaction with CLRs
            while (cur_undo != INVALID_LSN) {
                WalRecord urec;
                if (!log.read_record(cur_undo, urec)) return 0;
                if (urec.hdr.type == RecordType::BEGIN) break;
                Lsn clr = log.append_record(
                    RecordType::CLR,
                    tx.id,
                    last,
                    urec.hdr.prev_lsn,
                    urec.hdr.page_id,
                    urec.hdr.slot_id,
                    nullptr,
                    0,
                    urec.before_img,
                    urec.hdr.len_before,
                    static_cast<uint8_t>(urec.hdr.type)
                );
                if (urec.hdr.type == RecordType::INSERT) {
                    store.apply_delete(false, urec.hdr.page_id, urec.hdr.slot_id, clr);
                } else if (urec.hdr.type == RecordType::UPDATE) {
                    store.apply_update(false, urec.hdr.page_id, urec.hdr.slot_id, urec.before_img, urec.hdr.len_before, clr);
                } else if (urec.hdr.type == RecordType::DELETE_REC) {
                    store.apply_insert(false, urec.hdr.page_id, urec.hdr.slot_id, urec.before_img, urec.hdr.len_before, clr);
                }
                last = clr;
                cur_undo = urec.hdr.prev_lsn;
            }
            log.append_record(RecordType::END, tx.id, last, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            release_tx_locks(locks, tx.id);
            tx.active = false;
        }
    }

    // Commit any remaining will_commit transactions that had >=1 op
    for (uint32_t i = 0; i < NUM_TX; ++i) {
        if (txs[i].active && txs[i].will_commit) {
            Lsn lc = log.append_record(RecordType::COMMIT, txs[i].id, txs[i].last_lsn, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            log.append_record(RecordType::END, txs[i].id, lc, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            committed_tx[txs[i].id] = true;
            release_tx_locks(locks, txs[i].id);
            txs[i].active = false;
        }
    }

    // Build ground-truth oracle from committed transactions only
    for (uint32_t i = 0; i < history_count; ++i) {
        const RecordedOp &op = history[i];
        if (!committed_tx[op.tx_id]) continue;
        if (op.type == RecordType::INSERT) {
            oracle.apply_insert(true, op.page_id, op.slot_id, op.data, op.len, i + 1);
        } else if (op.type == RecordType::UPDATE) {
            oracle.apply_update(true, op.page_id, op.slot_id, op.data, op.len, i + 1);
        } else if (op.type == RecordType::DELETE_REC) {
            oracle.apply_delete(true, op.page_id, op.slot_id, i + 1);
        }
    }

    // Simulate Crash #1: lose unflushed buffer pool pages
    store.crash_lose_buffer();

    // Partial recovery crashing mid-undo (after 6 undo steps) to test CLR idempotency!
    AriesRecovery rec1;
    if (!rec1.recover(log, store, 6)) return 0;

    // Simulate Crash #2 during recovery (without flushing some pages or losing volatile tables)
    store.crash_lose_buffer();

    // Full ARIES recovery to completion
    AriesRecovery rec2;
    if (!rec2.recover(log, store)) return 0;

    // Verify recovered pages match ground-truth oracle slot-by-slot
    for (uint32_t p = 0; p < NUM_PAGES; ++p) {
        if (!store.verify_page_checksum(store.disk_pages[p])) return 0;
        const SlottedPage &rp = store.disk_pages[p];
        const SlottedPage &op = oracle.disk_pages[p];
        for (uint16_t s = 0; s < MAX_SLOTS; ++s) {
            if (rp.slots[s].occupied != op.slots[s].occupied) return 0;
            if (rp.slots[s].occupied) {
                if (rp.slots[s].length != op.slots[s].length) return 0;
                uint16_t roff = rp.slots[s].offset;
                uint16_t ooff = op.slots[s].offset;
                for (uint16_t k = 0; k < rp.slots[s].length; ++k) {
                    if (rp.data[roff + k] != op.data[ooff + k]) return 0;
                }
            }
        }
    }

    // Compute final deterministic XXH64 checksum across recovered state & recovery metrics
    XXH64_state_t hasher;
    XXH64_reset(&hasher, 0x736F6D6570736575ULL);
    for (uint32_t p = 0; p < NUM_PAGES; ++p) {
        const SlottedPage &rp = store.disk_pages[p];
        XXH64_update(&hasher, &rp.hdr.page_id, sizeof(rp.hdr.page_id));
        XXH64_update(&hasher, &rp.hdr.page_lsn, sizeof(rp.hdr.page_lsn));
        for (uint16_t s = 0; s < MAX_SLOTS; ++s) {
            uint8_t occ = rp.slots[s].occupied;
            XXH64_update(&hasher, &occ, sizeof(occ));
            if (occ) {
                XXH64_update(&hasher, &rp.slots[s].length, sizeof(rp.slots[s].length));
                XXH64_update(&hasher, &rp.data[rp.slots[s].offset], rp.slots[s].length);
            }
        }
    }
    XXH64_update(&hasher, &rec1.stats, sizeof(RecoveryStats));
    XXH64_update(&hasher, &rec2.stats, sizeof(RecoveryStats));
    XXH64_update(&hasher, &log.record_count, sizeof(log.record_count));

    return XXH64_digest(&hasher);
}
