#pragma once
#include "sbe_codec.hpp"
#include <stdint.h>
#include <stddef.h>

namespace b3 {

constexpr size_t NUM_INSTRUMENTS = 8;
constexpr size_t MAX_ORDERS_PER_BOOK = 2048;
constexpr size_t ORDER_HASH_CAP = 4096; // power of 2
constexpr size_t MAX_LEVELS_PER_SIDE = 128;

struct MboOrder {
    uint64_t order_id;
    int64_t price_ticks;
    int64_t size;
    uint8_t side; // 0 = Bid, 1 = Offer
    bool active;
    int32_t prev_slot;
    int32_t next_slot;
    int32_t level_idx;
};

struct PriceLevel {
    int64_t price_ticks;
    int64_t total_qty;
    uint32_t order_count;
    int32_t head_slot;
    int32_t tail_slot;
    bool active;
};

struct BookMetrics {
    int64_t best_bid;
    int64_t best_ask;
    int64_t bid_top5_qty;
    int64_t ask_top5_qty;
    uint64_t live_orders;
    uint64_t trade_volume;
    uint32_t last_rpt_seq;
};

class InstrumentBook {
public:
    void init(uint64_t security_id);
    void clear();

    void applyIncremental(const SbeIncEntry &e);
    void applySnapshot(const SbeSnapHeader &hdr, const SbeSnapEntry *entries);

    uint32_t exportSnapshotEntries(SbeSnapEntry *out, uint32_t max_out) const;
    BookMetrics computeMetrics() const;
    uint64_t digest() const;
    uint64_t securityId() const { return security_id_; }
    uint32_t lastRptSeq() const { return last_rpt_seq_; }
    void setLastRptSeq(uint32_t r) { last_rpt_seq_ = r; }

private:
    int32_t allocOrderSlot();
    void freeOrderSlot(int32_t slot);
    int32_t findOrderSlot(uint64_t order_id) const;
    void insertOrderHash(uint64_t order_id, int32_t slot);
    void removeOrderHash(uint64_t order_id);

    int32_t findOrCreateLevel(uint8_t side, int64_t price);
    void removeLevelIfEmpty(uint8_t side, int32_t lvl_idx);
    void unlinkOrderFromLevel(int32_t slot);

    void onNew(const SbeIncEntry &e);
    void onChange(const SbeIncEntry &e);
    void onDelete(const SbeIncEntry &e);
    void onDeleteThru(uint8_t side, uint32_t pos_no);
    void onDeleteFrom(uint8_t side, uint32_t pos_no);
    void onTrade(const SbeIncEntry &e);

    uint64_t security_id_;
    uint32_t last_rpt_seq_;
    uint64_t trade_volume_;
    uint64_t trade_count_;

    MboOrder orders_[MAX_ORDERS_PER_BOOK];
    int32_t free_head_;
    uint32_t order_bump_;
    uint32_t live_orders_;

    uint64_t hash_keys_[ORDER_HASH_CAP];
    int32_t hash_vals_[ORDER_HASH_CAP];

    PriceLevel levels_[2][MAX_LEVELS_PER_SIDE];
    uint32_t sorted_levels_[2][MAX_LEVELS_PER_SIDE];
    uint32_t num_sorted_[2];
};

} // namespace b3
