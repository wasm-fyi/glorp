#pragma once

#include "wal_types.hpp"
#include "wal_log.hpp"
#include "page_store.hpp"

namespace wal {

static constexpr uint32_t MAX_ACTIVE_TX = 256;

class AriesRecovery {
public:
    TxEntry tx_table[MAX_ACTIVE_TX];
    uint32_t tx_count;

    DirtyPageEntry dpt[NUM_PAGES];
    bool in_dpt[NUM_PAGES];

    RecoveryStats stats;

    void reset_tables();
    bool recover(WalLog &log, PageStore &store, uint32_t max_undo_steps_before_crash = 0xFFFFFFFFu);

private:
    int32_t find_tx(TxId tx_id) const;
    void upsert_tx(TxId tx_id, TxStatus status, Lsn last_lsn, Lsn undo_next_lsn);
    void remove_tx(TxId tx_id);
    void record_dirty_page(PageId pid, Lsn lsn);

    bool analysis_pass(const WalLog &log);
    bool redo_pass(const WalLog &log, PageStore &store);
    bool undo_pass(WalLog &log, PageStore &store, uint32_t max_steps);
};

} // namespace wal
