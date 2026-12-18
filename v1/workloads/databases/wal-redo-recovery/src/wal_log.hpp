#pragma once

#include "wal_types.hpp"

namespace wal {

static constexpr uint32_t MAX_WAL_RECORDS = 8192;
static constexpr uint32_t MAX_WAL_BYTES = 1024 * 1024;
static constexpr uint32_t MAX_CKPT_TX = 128;
static constexpr uint32_t MAX_CKPT_DPT = 128;

struct CheckpointPayload {
    uint32_t num_tx;
    uint32_t num_dpt;
    TxEntry tx_entries[MAX_CKPT_TX];
    DirtyPageEntry dpt_entries[MAX_CKPT_DPT];
};

class WalLog {
public:
    uint8_t *stream;
    uint32_t stream_len;
    uint32_t *lsn_to_offset;
    uint32_t record_count;
    Lsn next_lsn;
    Lsn master_ckpt_lsn;
    CheckpointPayload *ckpt_snapshots;
    uint32_t ckpt_count;

    void init();

    Lsn append_record(
        RecordType type,
        TxId tx_id,
        Lsn prev_lsn,
        Lsn undo_next_lsn,
        PageId page_id,
        uint16_t slot_id,
        const uint8_t *before_img,
        uint16_t len_before,
        const uint8_t *after_img,
        uint16_t len_after,
        uint8_t flags = 0
    );

    Lsn append_end_ckpt(const TxEntry *txs, uint32_t n_tx, const DirtyPageEntry *dpts, uint32_t n_dpt);

    bool read_record(Lsn lsn, WalRecord &out) const;
    const CheckpointPayload *get_ckpt_payload(uint16_t ckpt_idx) const;
    uint32_t compute_record_crc(const WalRecordHeader &hdr, const uint8_t *before_img, const uint8_t *after_img) const;
};

} // namespace wal
