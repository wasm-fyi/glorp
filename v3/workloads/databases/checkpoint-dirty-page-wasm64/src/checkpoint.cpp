#include "checkpoint.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

namespace db {

uint32_t FuzzyCheckpointCoordinator::compute_wal_tag(const WalRecord& rec) {
    uint32_t fields[6] = {
        rec.lsn,
        rec.prev_lsn,
        rec.tx_id,
        rec.page_id,
        rec.word_idx,
        rec.xor_val ^ (static_cast<uint32_t>(rec.type) << 24)
    };
    return XXH32(fields, sizeof(fields), 0x43484B50u);
}

void FuzzyCheckpointCoordinator::init() {
    wal_count_ = 0;
    next_lsn_ = 1;
    chkpt_in_progress_ = false;
    chkpt_begin_lsn_ = 0;
    chkpt_flush_cursor_ = 0;
    total_flushes_ = 0;
    concurrent_redirties_ = 0;
    memset(&master_, 0, sizeof(master_));

    for (uint32_t i = 0; i < MAX_TX; i++) {
        tx_table_[i] = TxEntry{i, 0, 0, false};
    }
    for (uint32_t p = 0; p < NUM_PAGES; p++) {
        dpt_[p] = DptEntry{0, false};
        pages_[p].page_lsn = 0;
        pages_[p].disk_lsn = 0;
        pages_[p].dirty = false;
        for (uint32_t w = 0; w < PAGE_WORDS; w++) {
            uint32_t init_val = (p * 0x9E3779B9u) ^ (w * 0x85EBCA6Bu) ^ 0x13572468u;
            pages_[p].mem[w] = init_val;
            pages_[p].disk[w] = init_val;
        }
    }
}

uint32_t FuzzyCheckpointCoordinator::append_wal(
    WalType type, uint32_t tx_id, uint32_t page_id, uint32_t word_idx, uint32_t xor_val, uint32_t prev_lsn
) {
    if (wal_count_ >= MAX_WAL) return 0;
    WalRecord& rec = wal_[wal_count_++];
    rec.lsn = next_lsn_++;
    rec.prev_lsn = prev_lsn;
    rec.tx_id = tx_id;
    rec.page_id = page_id;
    rec.word_idx = word_idx;
    rec.xor_val = xor_val;
    rec.type = type;
    rec.tag = compute_wal_tag(rec);
    return rec.lsn;
}

uint32_t FuzzyCheckpointCoordinator::tx_begin(uint32_t tx_id) {
    uint32_t slot = tx_id % MAX_TX;
    uint32_t lsn = append_wal(WalType::Begin, tx_id, 0, 0, 0, 0);
    if (lsn == 0) return 0;
    tx_table_[slot] = TxEntry{tx_id, lsn, lsn, true};
    return lsn;
}

uint32_t FuzzyCheckpointCoordinator::tx_update(uint32_t tx_id, uint32_t page_id, uint32_t word_idx, uint32_t xor_val) {
    uint32_t slot = tx_id % MAX_TX;
    uint32_t pid = page_id % NUM_PAGES;
    uint32_t widx = word_idx % PAGE_WORDS;
    if (!tx_table_[slot].active) return 0;

    uint32_t lsn = append_wal(WalType::Update, tx_id, pid, widx, xor_val, tx_table_[slot].last_lsn);
    if (lsn == 0) return 0;

    tx_table_[slot].last_lsn = lsn;
    pages_[pid].mem[widx] ^= xor_val;
    pages_[pid].page_lsn = lsn;
    pages_[pid].dirty = true;

    if (!dpt_[pid].dirty) {
        dpt_[pid].dirty = true;
        dpt_[pid].rec_lsn = lsn;
    }
    return lsn;
}

uint32_t FuzzyCheckpointCoordinator::tx_commit(uint32_t tx_id) {
    uint32_t slot = tx_id % MAX_TX;
    if (!tx_table_[slot].active) return 0;
    uint32_t lsn = append_wal(WalType::Commit, tx_id, 0, 0, 0, tx_table_[slot].last_lsn);
    if (lsn == 0) return 0;
    tx_table_[slot].active = false;
    tx_table_[slot].last_lsn = lsn;
    return lsn;
}

void FuzzyCheckpointCoordinator::begin_fuzzy_checkpoint() {
    chkpt_begin_lsn_ = append_wal(WalType::BeginCheckpoint, 0, 0, 0, 0, 0);
    chkpt_in_progress_ = true;
    chkpt_flush_cursor_ = 0;
}

uint32_t FuzzyCheckpointCoordinator::flush_dirty_batch(uint32_t max_pages) {
    if (!chkpt_in_progress_) return 0;
    uint32_t flushed = 0;
    uint32_t scanned = 0;

    while (scanned < NUM_PAGES && flushed < max_pages) {
        uint32_t pid = chkpt_flush_cursor_;
        chkpt_flush_cursor_ = (chkpt_flush_cursor_ + 1) % NUM_PAGES;
        scanned++;

        PageState& ps = pages_[pid];
        if (!ps.dirty) continue;

        // Flush only pages that were already dirty before or around the checkpoint window
        if (dpt_[pid].rec_lsn <= chkpt_begin_lsn_) {
            uint32_t snapshot_lsn = ps.page_lsn;
            for (uint32_t w = 0; w < PAGE_WORDS; w++) {
                ps.disk[w] = ps.mem[w];
            }
            ps.disk_lsn = snapshot_lsn;
            if (ps.page_lsn == snapshot_lsn) {
                ps.dirty = false;
                dpt_[pid].dirty = false;
                dpt_[pid].rec_lsn = 0;
            } else {
                // Concurrent write updated page during flush; keep dirty with newer recLSN
                dpt_[pid].rec_lsn = snapshot_lsn + 1;
                concurrent_redirties_++;
            }
            flushed++;
            total_flushes_++;
        }
    }
    return flushed;
}

bool FuzzyCheckpointCoordinator::end_fuzzy_checkpoint() {
    if (!chkpt_in_progress_) return false;

    uint32_t min_dpt_lsn = next_lsn_;
    uint32_t dpt_cnt = 0;
    for (uint32_t p = 0; p < NUM_PAGES; p++) {
        if (dpt_[p].dirty) {
            dpt_cnt++;
            if (dpt_[p].rec_lsn < min_dpt_lsn) {
                min_dpt_lsn = dpt_[p].rec_lsn;
            }
        }
    }

    uint32_t min_tx_lsn = next_lsn_;
    uint32_t tx_cnt = 0;
    for (uint32_t i = 0; i < MAX_TX; i++) {
        if (tx_table_[i].active) {
            tx_cnt++;
            if (tx_table_[i].first_lsn < min_tx_lsn) {
                min_tx_lsn = tx_table_[i].first_lsn;
            }
        }
    }

    uint32_t redo_lsn = min_dpt_lsn;
    uint32_t safe_trunc = chkpt_begin_lsn_;
    if (min_dpt_lsn < safe_trunc) safe_trunc = min_dpt_lsn;
    if (min_tx_lsn < safe_trunc) safe_trunc = min_tx_lsn;

    uint32_t end_lsn = append_wal(WalType::EndCheckpoint, 0, redo_lsn, safe_trunc, dpt_cnt, chkpt_begin_lsn_);
    if (end_lsn == 0) return false;

    master_.begin_lsn = chkpt_begin_lsn_;
    master_.end_lsn = end_lsn;
    master_.redo_lsn = redo_lsn;
    master_.safe_truncate_lsn = safe_trunc;
    master_.active_tx_count = tx_cnt;
    master_.dpt_count = dpt_cnt;
    chkpt_in_progress_ = false;
    return true;
}

bool FuzzyCheckpointCoordinator::verify_crash_recovery() const {
    // Simulate REDO pass starting from master_.redo_lsn over disk images
    uint32_t recovered[NUM_PAGES][PAGE_WORDS];
    uint32_t rec_lsns[NUM_PAGES];
    for (uint32_t p = 0; p < NUM_PAGES; p++) {
        rec_lsns[p] = pages_[p].disk_lsn;
        for (uint32_t w = 0; w < PAGE_WORDS; w++) {
            recovered[p][w] = pages_[p].disk[w];
        }
    }

    for (uint32_t i = 0; i < wal_count_; i++) {
        const WalRecord& rec = wal_[i];
        if (compute_wal_tag(rec) != rec.tag) return false;
        if (rec.lsn < master_.redo_lsn) continue;
        if (rec.type == WalType::Update) {
            uint32_t pid = rec.page_id;
            if (rec.lsn > rec_lsns[pid]) {
                recovered[pid][rec.word_idx] ^= rec.xor_val;
                rec_lsns[pid] = rec.lsn;
            }
        }
    }

    // Verify recovered state equals exact live memory buffer pages
    for (uint32_t p = 0; p < NUM_PAGES; p++) {
        for (uint32_t w = 0; w < PAGE_WORDS; w++) {
            if (recovered[p][w] != pages_[p].mem[w]) return false;
        }
    }
    return true;
}

uint64_t FuzzyCheckpointCoordinator::digest() const {
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, wal_count_);
    h = glorp_fnv1a64_u64(h, total_flushes_);
    h = glorp_fnv1a64_u64(h, master_.begin_lsn);
    h = glorp_fnv1a64_u64(h, master_.end_lsn);
    h = glorp_fnv1a64_u64(h, master_.redo_lsn);
    h = glorp_fnv1a64_u64(h, master_.safe_truncate_lsn);
    h = glorp_fnv1a64_u64(h, master_.active_tx_count);
    h = glorp_fnv1a64_u64(h, master_.dpt_count);
    for (uint32_t p = 0; p < NUM_PAGES; p++) {
        uint32_t ph = XXH32(pages_[p].mem, sizeof(pages_[p].mem), 0x57414C31u);
        h = glorp_fnv1a64_u64(h, ph);
        h = glorp_fnv1a64_u64(h, pages_[p].disk_lsn);
    }
    return h;
}

} // namespace db
