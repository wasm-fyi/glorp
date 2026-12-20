#ifndef CHECKPOINT_HPP
#define CHECKPOINT_HPP

#include <stdint.h>
#include <stddef.h>

namespace db {

constexpr uint32_t NUM_PAGES = 64;
constexpr uint32_t PAGE_WORDS = 8; // 32 bytes per page
constexpr uint32_t MAX_TX = 32;
constexpr uint32_t MAX_WAL = 4096;

enum class WalType : uint8_t {
    Begin = 1,
    Update = 2,
    Commit = 3,
    BeginCheckpoint = 4,
    EndCheckpoint = 5,
};

struct WalRecord {
    uint32_t lsn;
    uint32_t prev_lsn;
    uint32_t tx_id;
    uint32_t page_id;
    uint32_t word_idx;
    uint32_t xor_val;
    WalType type;
    uint32_t tag;
};

struct TxEntry {
    uint32_t tx_id;
    uint32_t first_lsn;
    uint32_t last_lsn;
    bool active;
};

struct DptEntry {
    uint32_t rec_lsn;
    bool dirty;
};

struct PageState {
    uint32_t mem[PAGE_WORDS];
    uint32_t disk[PAGE_WORDS];
    uint32_t page_lsn;
    uint32_t disk_lsn;
    bool dirty;
};

struct MasterCheckpointRecord {
    uint32_t begin_lsn;
    uint32_t end_lsn;
    uint32_t redo_lsn;
    uint32_t safe_truncate_lsn;
    uint32_t active_tx_count;
    uint32_t dpt_count;
};

class FuzzyCheckpointCoordinator {
public:
    void init();

    uint32_t tx_begin(uint32_t tx_id);
    uint32_t tx_update(uint32_t tx_id, uint32_t page_id, uint32_t word_idx, uint32_t xor_val);
    uint32_t tx_commit(uint32_t tx_id);

    void begin_fuzzy_checkpoint();
    uint32_t flush_dirty_batch(uint32_t max_pages);
    bool end_fuzzy_checkpoint();

    bool verify_crash_recovery() const;
    uint64_t digest() const;

    uint32_t current_lsn() const { return next_lsn_ - 1; }
    const MasterCheckpointRecord& master() const { return master_; }

private:
    uint32_t append_wal(WalType type, uint32_t tx_id, uint32_t page_id, uint32_t word_idx, uint32_t xor_val, uint32_t prev_lsn);
    static uint32_t compute_wal_tag(const WalRecord& rec);

    WalRecord wal_[MAX_WAL];
    uint32_t wal_count_ = 0;
    uint32_t next_lsn_ = 1;

    TxEntry tx_table_[MAX_TX];
    DptEntry dpt_[NUM_PAGES];
    PageState pages_[NUM_PAGES];

    bool chkpt_in_progress_ = false;
    uint32_t chkpt_begin_lsn_ = 0;
    uint32_t chkpt_flush_cursor_ = 0;
    uint32_t total_flushes_ = 0;
    uint32_t concurrent_redirties_ = 0;
    MasterCheckpointRecord master_{};
};

} // namespace db

#endif // CHECKPOINT_HPP
