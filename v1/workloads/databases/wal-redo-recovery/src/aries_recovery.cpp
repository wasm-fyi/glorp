#include "aries_recovery.hpp"

namespace wal {

void AriesRecovery::reset_tables() {
    tx_count = 0;
    for (uint32_t i = 0; i < NUM_PAGES; ++i) {
        in_dpt[i] = false;
        dpt[i].page_id = i;
        dpt[i].rec_lsn = INVALID_LSN;
    }
    stats = {};
}

int32_t AriesRecovery::find_tx(TxId tx_id) const {
    for (uint32_t i = 0; i < tx_count; ++i) {
        if (tx_table[i].tx_id == tx_id) return static_cast<int32_t>(i);
    }
    return -1;
}

void AriesRecovery::upsert_tx(TxId tx_id, TxStatus status, Lsn last_lsn, Lsn undo_next_lsn) {
    int32_t idx = find_tx(tx_id);
    if (idx >= 0) {
        tx_table[idx].status = status;
        tx_table[idx].last_lsn = last_lsn;
        tx_table[idx].undo_next_lsn = undo_next_lsn;
        return;
    }
    if (tx_count < MAX_ACTIVE_TX) {
        tx_table[tx_count++] = TxEntry{tx_id, status, last_lsn, undo_next_lsn};
    }
}

void AriesRecovery::remove_tx(TxId tx_id) {
    int32_t idx = find_tx(tx_id);
    if (idx < 0) return;
    uint32_t u = static_cast<uint32_t>(idx);
    tx_table[u] = tx_table[--tx_count];
}

void AriesRecovery::record_dirty_page(PageId pid, Lsn lsn) {
    if (pid >= NUM_PAGES) return;
    if (!in_dpt[pid]) {
        in_dpt[pid] = true;
        dpt[pid].page_id = pid;
        dpt[pid].rec_lsn = lsn;
    }
}

bool AriesRecovery::analysis_pass(const WalLog &log) {
    Lsn scan_start = 1;
    if (log.master_ckpt_lsn != INVALID_LSN) {
        WalRecord rec;
        if (!log.read_record(log.master_ckpt_lsn, rec)) return false;
        if (rec.hdr.type == RecordType::BEGIN_CKPT) {
            scan_start = log.master_ckpt_lsn + 1;
        }
    }

    for (Lsn lsn = scan_start; lsn < log.next_lsn; ++lsn) {
        WalRecord rec;
        if (!log.read_record(lsn, rec)) return false;
        stats.analysis_records++;

        switch (rec.hdr.type) {
            case RecordType::BEGIN_CKPT:
                break;
            case RecordType::END_CKPT: {
                const CheckpointPayload *cp = log.get_ckpt_payload(rec.hdr.slot_id);
                if (!cp) return false;
                for (uint32_t i = 0; i < cp->num_tx; ++i) {
                    const TxEntry &te = cp->tx_entries[i];
                    if (find_tx(te.tx_id) < 0) {
                        upsert_tx(te.tx_id, te.status, te.last_lsn, te.undo_next_lsn);
                    }
                }
                for (uint32_t i = 0; i < cp->num_dpt; ++i) {
                    const DirtyPageEntry &de = cp->dpt_entries[i];
                    if (de.page_id < NUM_PAGES) {
                        if (!in_dpt[de.page_id] || de.rec_lsn < dpt[de.page_id].rec_lsn) {
                            in_dpt[de.page_id] = true;
                            dpt[de.page_id].rec_lsn = de.rec_lsn;
                        }
                    }
                }
                break;
            }
            case RecordType::BEGIN:
                upsert_tx(rec.hdr.tx_id, TxStatus::RUNNING, lsn, INVALID_LSN);
                break;
            case RecordType::INSERT:
            case RecordType::UPDATE:
            case RecordType::DELETE_REC:
                upsert_tx(rec.hdr.tx_id, TxStatus::RUNNING, lsn, lsn);
                record_dirty_page(rec.hdr.page_id, lsn);
                break;
            case RecordType::CLR:
                upsert_tx(rec.hdr.tx_id, TxStatus::ABORTING, lsn, rec.hdr.undo_next_lsn);
                record_dirty_page(rec.hdr.page_id, lsn);
                break;
            case RecordType::COMMIT:
                upsert_tx(rec.hdr.tx_id, TxStatus::COMMITTING, lsn, INVALID_LSN);
                break;
            case RecordType::ABORT: {
                int32_t idx = find_tx(rec.hdr.tx_id);
                Lsn undo_next = (idx >= 0) ? tx_table[idx].undo_next_lsn : rec.hdr.prev_lsn;
                upsert_tx(rec.hdr.tx_id, TxStatus::ABORTING, lsn, undo_next);
                break;
            }
            case RecordType::END:
                remove_tx(rec.hdr.tx_id);
                break;
        }
    }

    // Write END records for committed transactions lacking an END record, and count losers.
    uint32_t losers = 0;
    for (uint32_t i = 0; i < tx_count; ++i) {
        if (tx_table[i].status != TxStatus::COMMITTING) {
            losers++;
        }
    }
    stats.loser_txs = losers;
    return true;
}

bool AriesRecovery::redo_pass(const WalLog &log, PageStore &store) {
    Lsn min_rec_lsn = INVALID_LSN;
    for (uint32_t p = 0; p < NUM_PAGES; ++p) {
        if (in_dpt[p] && dpt[p].rec_lsn != INVALID_LSN) {
            if (min_rec_lsn == INVALID_LSN || dpt[p].rec_lsn < min_rec_lsn) {
                min_rec_lsn = dpt[p].rec_lsn;
            }
        }
    }
    if (min_rec_lsn == INVALID_LSN) return true;

    for (Lsn lsn = min_rec_lsn; lsn < log.next_lsn; ++lsn) {
        WalRecord rec;
        if (!log.read_record(lsn, rec)) return false;

        bool is_redoable = (rec.hdr.type == RecordType::INSERT ||
                            rec.hdr.type == RecordType::UPDATE ||
                            rec.hdr.type == RecordType::DELETE_REC ||
                            rec.hdr.type == RecordType::CLR);
        if (!is_redoable) continue;
        stats.redo_considered++;

        PageId pid = rec.hdr.page_id;
        if (pid >= NUM_PAGES || !in_dpt[pid] || lsn < dpt[pid].rec_lsn) {
            stats.redo_skipped_dpt++;
            continue;
        }

        if (!store.verify_page_checksum(store.disk_pages[pid])) return false;

        if (store.disk_pages[pid].hdr.page_lsn >= lsn) {
            dpt[pid].rec_lsn = store.disk_pages[pid].hdr.page_lsn + 1;
            stats.redo_skipped_lsn++;
            continue;
        }

        if (rec.hdr.type == RecordType::INSERT) {
            store.apply_insert(true, pid, rec.hdr.slot_id, rec.after_img, rec.hdr.len_after, lsn);
        } else if (rec.hdr.type == RecordType::UPDATE) {
            store.apply_update(true, pid, rec.hdr.slot_id, rec.after_img, rec.hdr.len_after, lsn);
        } else if (rec.hdr.type == RecordType::DELETE_REC) {
            store.apply_delete(true, pid, rec.hdr.slot_id, lsn);
        } else if (rec.hdr.type == RecordType::CLR) {
            uint8_t op = rec.hdr.flags;
            if (op == static_cast<uint8_t>(RecordType::INSERT)) {
                store.apply_delete(true, pid, rec.hdr.slot_id, lsn);
            } else if (op == static_cast<uint8_t>(RecordType::UPDATE)) {
                store.apply_update(true, pid, rec.hdr.slot_id, rec.after_img, rec.hdr.len_after, lsn);
            } else if (op == static_cast<uint8_t>(RecordType::DELETE_REC)) {
                store.apply_insert(true, pid, rec.hdr.slot_id, rec.after_img, rec.hdr.len_after, lsn);
            }
        }
        stats.redo_applied++;
    }
    return true;
}

namespace {
struct UndoItem {
    Lsn lsn;
    TxId tx_id;
};

void heap_push(UndoItem *heap, uint32_t &sz, UndoItem item) {
    uint32_t idx = sz++;
    heap[idx] = item;
    while (idx > 0) {
        uint32_t parent = (idx - 1) >> 1;
        if (heap[parent].lsn >= heap[idx].lsn) break;
        UndoItem tmp = heap[parent];
        heap[parent] = heap[idx];
        heap[idx] = tmp;
        idx = parent;
    }
}

UndoItem heap_pop(UndoItem *heap, uint32_t &sz) {
    UndoItem top = heap[0];
    heap[0] = heap[--sz];
    uint32_t idx = 0;
    while (true) {
        uint32_t left = idx * 2 + 1;
        uint32_t right = left + 1;
        uint32_t largest = idx;
        if (left < sz && heap[left].lsn > heap[largest].lsn) largest = left;
        if (right < sz && heap[right].lsn > heap[largest].lsn) largest = right;
        if (largest == idx) break;
        UndoItem tmp = heap[idx];
        heap[idx] = heap[largest];
        heap[largest] = tmp;
        idx = largest;
    }
    return top;
}
} // namespace

bool AriesRecovery::undo_pass(WalLog &log, PageStore &store, uint32_t max_steps) {
    UndoItem heap[MAX_ACTIVE_TX];
    uint32_t heap_sz = 0;

    // Emit END for committing transactions that already committed before crash.
    for (uint32_t i = 0; i < tx_count; ++i) {
        if (tx_table[i].status == TxStatus::COMMITTING) {
            log.append_record(RecordType::END, tx_table[i].tx_id, tx_table[i].last_lsn, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
        } else {
            Lsn start_undo = tx_table[i].undo_next_lsn;
            if (start_undo == INVALID_LSN) {
                log.append_record(RecordType::END, tx_table[i].tx_id, tx_table[i].last_lsn, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            } else {
                heap_push(heap, heap_sz, UndoItem{start_undo, tx_table[i].tx_id});
            }
        }
    }

    while (heap_sz > 0) {
        if (stats.undo_steps >= max_steps) {
            return true;
        }
        UndoItem cur = heap_pop(heap, heap_sz);
        WalRecord rec;
        if (!log.read_record(cur.lsn, rec)) return false;

        int32_t tx_idx = find_tx(cur.tx_id);
        if (tx_idx < 0) return false;

        if (rec.hdr.type == RecordType::CLR) {
            stats.undo_steps++;
            if (rec.hdr.undo_next_lsn != INVALID_LSN) {
                heap_push(heap, heap_sz, UndoItem{rec.hdr.undo_next_lsn, cur.tx_id});
            } else {
                log.append_record(RecordType::END, cur.tx_id, tx_table[tx_idx].last_lsn, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
                remove_tx(cur.tx_id);
            }
            continue;
        }

        if (rec.hdr.type == RecordType::BEGIN) {
            log.append_record(RecordType::END, cur.tx_id, tx_table[tx_idx].last_lsn, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            remove_tx(cur.tx_id);
            continue;
        }

        Lsn next_undo = rec.hdr.prev_lsn;
        Lsn clr_lsn = log.append_record(
            RecordType::CLR,
            cur.tx_id,
            tx_table[tx_idx].last_lsn,
            next_undo,
            rec.hdr.page_id,
            rec.hdr.slot_id,
            nullptr,
            0,
            rec.before_img,
            rec.hdr.len_before,
            static_cast<uint8_t>(rec.hdr.type)
        );
        if (clr_lsn == INVALID_LSN) return false;

        tx_table[tx_idx].last_lsn = clr_lsn;
        tx_table[tx_idx].undo_next_lsn = next_undo;
        stats.clrs_written++;
        stats.undo_steps++;

        if (rec.hdr.type == RecordType::INSERT) {
            store.apply_delete(true, rec.hdr.page_id, rec.hdr.slot_id, clr_lsn);
        } else if (rec.hdr.type == RecordType::UPDATE) {
            store.apply_update(true, rec.hdr.page_id, rec.hdr.slot_id, rec.before_img, rec.hdr.len_before, clr_lsn);
        } else if (rec.hdr.type == RecordType::DELETE_REC) {
            store.apply_insert(true, rec.hdr.page_id, rec.hdr.slot_id, rec.before_img, rec.hdr.len_before, clr_lsn);
        }

        if (next_undo != INVALID_LSN) {
            heap_push(heap, heap_sz, UndoItem{next_undo, cur.tx_id});
        } else {
            log.append_record(RecordType::END, cur.tx_id, clr_lsn, INVALID_LSN, 0, 0, nullptr, 0, nullptr, 0);
            remove_tx(cur.tx_id);
        }
    }

    return true;
}

bool AriesRecovery::recover(WalLog &log, PageStore &store, uint32_t max_undo_steps_before_crash) {
    reset_tables();
    if (!analysis_pass(log)) return false;
    if (!redo_pass(log, store)) return false;
    if (!undo_pass(log, store, max_undo_steps_before_crash)) return false;
    return true;
}

} // namespace wal
