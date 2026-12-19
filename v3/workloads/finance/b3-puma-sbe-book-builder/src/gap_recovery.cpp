#include "gap_recovery.hpp"
#include "xxhash.h"
#include <string.h>

extern "C" {
void sbe_mm_reset(void);
void sbe_mm_push_inc_packet(int32_t slot, const void *src_ptr, int32_t nbytes);
void sbe_mm_load_inc_packet(int32_t slot, void *dst_ptr, int32_t nbytes);
void sbe_mm_push_snap_frame(int32_t inst_idx, const void *src_ptr, int32_t nbytes);
void sbe_mm_load_snap_frame(int32_t inst_idx, void *dst_ptr, int32_t nbytes);
int32_t sbe_bh_check_seq(int32_t expected_seq, int32_t pkt_seq);
uint64_t sbe_mm_ring_bytes(void);
}

namespace b3 {

void FeedHandler::init(const uint64_t *security_ids) {
    for (size_t i = 0; i < NUM_INSTRUMENTS; ++i) {
        sec_ids_[i] = security_ids[i];
    }
    reset();
}

void FeedHandler::reset() {
    sbe_mm_reset();
    for (size_t i = 0; i < NUM_INSTRUMENTS; ++i) {
        books_[i].init(sec_ids_[i]);
        snap_lens_[i] = 0;
    }
    state_ = FeedState::Synced;
    expected_seq_ = 1;
    ring_write_cursor_ = 0;
    gap_buf_count_ = 0;
    memset(&stats_, 0, sizeof(stats_));
}

int32_t FeedHandler::findInstrument(uint64_t security_id) const {
    for (size_t i = 0; i < NUM_INSTRUMENTS; ++i) {
        if (sec_ids_[i] == security_id) return static_cast<int32_t>(i);
    }
    return -1;
}

void FeedHandler::publishSnapshot(uint32_t inst_idx, const uint8_t *snap_pkt, size_t len) {
    if (inst_idx >= NUM_INSTRUMENTS || len > sizeof(scratch_snap_)) return;
    snap_lens_[inst_idx] = static_cast<uint32_t>(len);
    sbe_mm_push_snap_frame(static_cast<int32_t>(inst_idx), snap_pkt, static_cast<int32_t>(len));
}

void FeedHandler::decodeAndApplyInc(const uint8_t *pkt, size_t len, bool is_replay) {
    SbeReader rd(pkt, len);
    SbePacketHeader hdr{};
    if (!rd.readHeader(hdr)) return;
    if (hdr.template_id == static_cast<uint16_t>(TemplateId::SequenceReset)) {
        return;
    }
    if (hdr.template_id != static_cast<uint16_t>(TemplateId::IncrementalMBO)) return;

    uint16_t num_entries = 0;
    if (!rd.readIncGroupHeader(num_entries)) return;

    for (uint16_t i = 0; i < num_entries; ++i) {
        SbeIncEntry e{};
        if (!rd.readIncEntry(e)) break;
        int32_t idx = findInstrument(e.security_id);
        if (idx < 0) continue;
        InstrumentBook &bk = books_[idx];
        if (is_replay && e.rpt_seq <= bk.lastRptSeq()) {
            stats_.entries_skipped_stale++;
            continue;
        }
        bk.applyIncremental(e);
        stats_.entries_applied++;
    }
}

void FeedHandler::onIncrementalPacket(const uint8_t *pkt, size_t len) {
    if (len > 1024u) return;
    SbeReader rd(pkt, len);
    SbePacketHeader hdr{};
    if (!rd.readHeader(hdr)) return;

    uint32_t slot = ring_write_cursor_ & 1023u;
    ring_write_cursor_++;
    sbe_mm_push_inc_packet(static_cast<int32_t>(slot), pkt, static_cast<int32_t>(len));

    if (state_ == FeedState::GapBuffering) {
        if (hdr.msg_seq_num < expected_seq_) {
            stats_.dups_dropped++;
            return;
        }
        if (gap_buf_count_ < 256u) {
            gap_buf_[gap_buf_count_++] = { hdr.msg_seq_num, static_cast<uint16_t>(slot), static_cast<uint16_t>(len) };
        }
        if (gap_buf_count_ >= 4u) {
            triggerSnapshotRecovery();
        }
        return;
    }

    int32_t cmp = sbe_bh_check_seq(static_cast<int32_t>(expected_seq_), static_cast<int32_t>(hdr.msg_seq_num));
    if (cmp == 0) {
        stats_.packets_in_order++;
        expected_seq_++;
        decodeAndApplyInc(pkt, len, false);
    } else if (cmp > 0) {
        stats_.gaps_detected++;
        state_ = FeedState::GapBuffering;
        gap_buf_count_ = 0;
        gap_buf_[gap_buf_count_++] = { hdr.msg_seq_num, static_cast<uint16_t>(slot), static_cast<uint16_t>(len) };
    } else {
        stats_.dups_dropped++;
    }
}

void FeedHandler::triggerSnapshotRecovery() {
    if (state_ != FeedState::GapBuffering) return;

    // 1. Load each instrument's latest SnapshotFullRefresh from Memory 1 Region B into Memory 0
    uint32_t max_snap_seq = 0;
    for (size_t i = 0; i < NUM_INSTRUMENTS; ++i) {
        uint32_t slen = snap_lens_[i];
        if (slen == 0) continue;
        sbe_mm_load_snap_frame(static_cast<int32_t>(i), scratch_snap_, static_cast<int32_t>(slen));

        SbeReader rd(scratch_snap_, slen);
        SbePacketHeader phdr{};
        SbeSnapHeader shdr{};
        if (!rd.readHeader(phdr) || !rd.readSnapHeader(shdr)) continue;
        uint32_t n = shdr.num_entries < MAX_ORDERS_PER_BOOK ? shdr.num_entries : static_cast<uint32_t>(MAX_ORDERS_PER_BOOK);
        for (uint32_t k = 0; k < n; ++k) {
            if (!rd.readSnapEntry(scratch_snap_entries_[k])) {
                n = k;
                break;
            }
        }
        shdr.num_entries = n;
        books_[i].applySnapshot(shdr, scratch_snap_entries_);
        stats_.snapshots_applied++;
        if (shdr.last_msg_seq_num > max_snap_seq) {
            max_snap_seq = shdr.last_msg_seq_num;
        }
    }

    // 2. Sort buffered incremental frames by MsgSeqNum (insertion sort on <= 256 slots)
    for (uint32_t i = 1; i < gap_buf_count_; ++i) {
        BufferedSlot key = gap_buf_[i];
        uint32_t j = i;
        while (j > 0 && gap_buf_[j - 1u].seq > key.seq) {
            gap_buf_[j] = gap_buf_[j - 1u];
            --j;
        }
        gap_buf_[j] = key;
    }

    // 3. Replay buffered packets from Memory 1 Region A, filtering stale RptSeq <= SnapRptSeq
    uint32_t next_seq = max_snap_seq + 1u;
    uint32_t prev_seq = 0;
    for (uint32_t i = 0; i < gap_buf_count_; ++i) {
        const BufferedSlot &bs = gap_buf_[i];
        if (bs.seq == prev_seq) {
            stats_.dups_dropped++;
            continue;
        }
        prev_seq = bs.seq;
        if (bs.seq <= max_snap_seq) continue;

        sbe_mm_load_inc_packet(static_cast<int32_t>(bs.slot), scratch_pkt_, static_cast<int32_t>(bs.len));
        decodeAndApplyInc(scratch_pkt_, bs.len, true);
        stats_.packets_replayed++;
        if (bs.seq >= next_seq) {
            next_seq = bs.seq + 1u;
        }
    }

    expected_seq_ = next_seq;
    gap_buf_count_ = 0;
    state_ = FeedState::Synced;
    stats_.gaps_recovered++;
}

uint64_t FeedHandler::digestAll() const {
    uint64_t h = sbe_mm_ring_bytes();
    h = XXH64(&stats_, sizeof(stats_), h);
    for (size_t i = 0; i < NUM_INSTRUMENTS; ++i) {
        BookMetrics m = books_[i].computeMetrics();
        uint64_t bd = books_[i].digest();
        h = XXH64(&m, sizeof(m), h ^ bd);
    }
    return h;
}

} // namespace b3
