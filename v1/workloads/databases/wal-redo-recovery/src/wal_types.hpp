#pragma once

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

namespace wal {

using Lsn = uint32_t;
using TxId = uint32_t;
using PageId = uint32_t;

static constexpr Lsn INVALID_LSN = 0;
static constexpr uint32_t PAGE_SIZE = 512;
static constexpr uint32_t NUM_PAGES = 96;
static constexpr uint32_t MAX_SLOTS = 10;
static constexpr uint32_t MAX_PAYLOAD = 32;

enum class RecordType : uint8_t {
    BEGIN = 1,
    INSERT = 2,
    UPDATE = 3,
    DELETE_REC = 4,
    CLR = 5,
    COMMIT = 6,
    ABORT = 7,
    END = 8,
    BEGIN_CKPT = 9,
    END_CKPT = 10,
};

enum class TxStatus : uint8_t {
    RUNNING = 1,
    COMMITTING = 2,
    ABORTING = 3,
};

struct WalRecordHeader {
    Lsn lsn;
    Lsn prev_lsn;
    Lsn undo_next_lsn;
    TxId tx_id;
    PageId page_id;
    uint16_t slot_id;
    uint16_t len_before;
    uint16_t len_after;
    RecordType type;
    uint8_t flags;
    uint32_t crc32;
};

struct WalRecord {
    WalRecordHeader hdr;
    uint8_t before_img[MAX_PAYLOAD];
    uint8_t after_img[MAX_PAYLOAD];
};

struct TxEntry {
    TxId tx_id;
    TxStatus status;
    Lsn last_lsn;
    Lsn undo_next_lsn;
};

struct DirtyPageEntry {
    PageId page_id;
    Lsn rec_lsn;
};

struct SlotMeta {
    uint16_t offset;
    uint16_t length;
    uint8_t occupied;
    uint8_t reserved;
};

struct PageHeader {
    PageId page_id;
    Lsn page_lsn;
    uint16_t slot_count;
    uint16_t free_ptr;
    uint32_t checksum;
};

struct SlottedPage {
    PageHeader hdr;
    SlotMeta slots[MAX_SLOTS];
    uint8_t data[PAGE_SIZE - sizeof(PageHeader) - sizeof(SlotMeta) * MAX_SLOTS];
};

static_assert(sizeof(SlottedPage) == PAGE_SIZE, "SlottedPage must be 512 bytes");

struct RecoveryStats {
    uint32_t analysis_records;
    uint32_t redo_considered;
    uint32_t redo_applied;
    uint32_t redo_skipped_dpt;
    uint32_t redo_skipped_lsn;
    uint32_t undo_steps;
    uint32_t clrs_written;
    uint32_t loser_txs;
};

} // namespace wal
