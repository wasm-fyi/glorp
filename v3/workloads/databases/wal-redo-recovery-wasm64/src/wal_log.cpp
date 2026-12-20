#include "wal_log.hpp"
#include "xxhash.h"
#include <string.h>

namespace wal {

void WalLog::init() {
    stream = static_cast<uint8_t *>(glorp_malloc(MAX_WAL_BYTES));
    lsn_to_offset = static_cast<uint32_t *>(glorp_calloc(MAX_WAL_RECORDS + 1, sizeof(uint32_t)));
    ckpt_snapshots = static_cast<CheckpointPayload *>(glorp_calloc(16, sizeof(CheckpointPayload)));
    stream_len = 0;
    record_count = 0;
    next_lsn = 1;
    master_ckpt_lsn = INVALID_LSN;
    ckpt_count = 0;
}

uint32_t WalLog::compute_record_crc(
    const WalRecordHeader &hdr,
    const uint8_t *before_img,
    const uint8_t *after_img
) const {
    WalRecordHeader clean = hdr;
    clean.crc32 = 0;
    XXH32_state_t state;
    XXH32_reset(&state, 0x1B873593u);
    XXH32_update(&state, &clean, sizeof(WalRecordHeader));
    if (hdr.len_before > 0 && before_img) {
        XXH32_update(&state, before_img, hdr.len_before);
    }
    if (hdr.len_after > 0 && after_img) {
        XXH32_update(&state, after_img, hdr.len_after);
    }
    return XXH32_digest(&state);
}

Lsn WalLog::append_record(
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
    uint8_t flags
) {
    if (next_lsn >= MAX_WAL_RECORDS) return INVALID_LSN;
    if (len_before > MAX_PAYLOAD) len_before = MAX_PAYLOAD;
    if (len_after > MAX_PAYLOAD) len_after = MAX_PAYLOAD;

    uint32_t rec_size = static_cast<uint32_t>(sizeof(WalRecordHeader)) + len_before + len_after;
    if (stream_len + rec_size > MAX_WAL_BYTES) return INVALID_LSN;

    Lsn lsn = next_lsn++;
    WalRecordHeader hdr;
    hdr.lsn = lsn;
    hdr.prev_lsn = prev_lsn;
    hdr.undo_next_lsn = undo_next_lsn;
    hdr.tx_id = tx_id;
    hdr.page_id = page_id;
    hdr.slot_id = slot_id;
    hdr.len_before = len_before;
    hdr.len_after = len_after;
    hdr.type = type;
    hdr.flags = flags;
    hdr.crc32 = compute_record_crc(hdr, before_img, after_img);

    lsn_to_offset[lsn] = stream_len;
    memcpy(stream + stream_len, &hdr, sizeof(WalRecordHeader));
    stream_len += static_cast<uint32_t>(sizeof(WalRecordHeader));
    if (len_before > 0 && before_img) {
        memcpy(stream + stream_len, before_img, len_before);
        stream_len += len_before;
    }
    if (len_after > 0 && after_img) {
        memcpy(stream + stream_len, after_img, len_after);
        stream_len += len_after;
    }
    record_count++;
    return lsn;
}

Lsn WalLog::append_end_ckpt(const TxEntry *txs, uint32_t n_tx, const DirtyPageEntry *dpts, uint32_t n_dpt) {
    if (ckpt_count >= 16) return INVALID_LSN;
    uint16_t idx = static_cast<uint16_t>(ckpt_count++);
    CheckpointPayload &cp = ckpt_snapshots[idx];
    cp.num_tx = n_tx > MAX_CKPT_TX ? MAX_CKPT_TX : n_tx;
    cp.num_dpt = n_dpt > MAX_CKPT_DPT ? MAX_CKPT_DPT : n_dpt;
    for (uint32_t i = 0; i < cp.num_tx; ++i) cp.tx_entries[i] = txs[i];
    for (uint32_t i = 0; i < cp.num_dpt; ++i) cp.dpt_entries[i] = dpts[i];
    return append_record(RecordType::END_CKPT, 0, INVALID_LSN, INVALID_LSN, 0, idx, nullptr, 0, nullptr, 0);
}

bool WalLog::read_record(Lsn lsn, WalRecord &out) const {
    if (lsn == INVALID_LSN || lsn >= next_lsn) return false;
    uint32_t off = lsn_to_offset[lsn];
    if (off + sizeof(WalRecordHeader) > stream_len) return false;
    memcpy(&out.hdr, stream + off, sizeof(WalRecordHeader));
    if (out.hdr.lsn != lsn) return false;
    uint32_t pos = off + static_cast<uint32_t>(sizeof(WalRecordHeader));
    if (out.hdr.len_before > MAX_PAYLOAD || out.hdr.len_after > MAX_PAYLOAD) return false;
    if (pos + out.hdr.len_before + out.hdr.len_after > stream_len) return false;
    if (out.hdr.len_before > 0) {
        memcpy(out.before_img, stream + pos, out.hdr.len_before);
        pos += out.hdr.len_before;
    }
    if (out.hdr.len_after > 0) {
        memcpy(out.after_img, stream + pos, out.hdr.len_after);
    }
    uint32_t expected_crc = compute_record_crc(out.hdr, out.before_img, out.after_img);
    return expected_crc == out.hdr.crc32;
}

const CheckpointPayload *WalLog::get_ckpt_payload(uint16_t ckpt_idx) const {
    if (ckpt_idx >= ckpt_count) return nullptr;
    return &ckpt_snapshots[ckpt_idx];
}

} // namespace wal
