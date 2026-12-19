#pragma once
#include "order_book.hpp"
#include "sbe_codec.hpp"
#include <stdint.h>
#include <stddef.h>

namespace b3 {

enum class FeedState : uint8_t {
    Synced = 0,
    GapBuffering = 1,
};

struct BufferedSlot {
    uint32_t seq;
    uint16_t slot;
    uint16_t len;
};

struct RecoveryStats {
    uint64_t packets_in_order;
    uint64_t gaps_detected;
    uint64_t gaps_recovered;
    uint64_t dups_dropped;
    uint64_t packets_replayed;
    uint64_t entries_applied;
    uint64_t entries_skipped_stale;
    uint64_t snapshots_applied;
};

class FeedHandler {
public:
    void init(const uint64_t *security_ids);
    void reset();

    void publishSnapshot(uint32_t inst_idx, const uint8_t *snap_pkt, size_t len);
    void onIncrementalPacket(const uint8_t *pkt, size_t len);
    void triggerSnapshotRecovery();

    int32_t findInstrument(uint64_t security_id) const;
    const InstrumentBook &book(size_t idx) const { return books_[idx]; }
    InstrumentBook &bookMut(size_t idx) { return books_[idx]; }
    const RecoveryStats &stats() const { return stats_; }
    FeedState state() const { return state_; }
    uint64_t digestAll() const;

private:
    void decodeAndApplyInc(const uint8_t *pkt, size_t len, bool is_replay);

    InstrumentBook books_[NUM_INSTRUMENTS];
    uint64_t sec_ids_[NUM_INSTRUMENTS];
    uint32_t snap_lens_[NUM_INSTRUMENTS];

    FeedState state_;
    uint32_t expected_seq_;
    uint32_t ring_write_cursor_;
    BufferedSlot gap_buf_[256];
    uint32_t gap_buf_count_;
    RecoveryStats stats_;

    uint8_t scratch_pkt_[2048];
    uint8_t scratch_snap_[65536];
    SbeSnapEntry scratch_snap_entries_[MAX_ORDERS_PER_BOOK];
};

} // namespace b3
