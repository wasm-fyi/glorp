#pragma once

#include "types.hpp"
#include "order_slab.hpp"
#include "order_index.hpp"
#include "price_book_side.hpp"
#include "xxhash.h"

namespace l3 {

class MatchingEngine {
public:
    MatchingEngine();
    ~MatchingEngine();

    void init(StpPolicy stp_policy, uint32_t expected_orders);

    ExecResult submit_limit(
        uint64_t order_id,
        uint32_t trader_id,
        Side side,
        int64_t price_ticks,
        uint64_t qty,
        TimeInForce tif,
        uint32_t seq
    );

    ExecResult submit_market(
        uint64_t order_id,
        uint32_t trader_id,
        Side side,
        uint64_t qty,
        uint32_t seq
    );

    bool cancel_order(uint64_t order_id);

    ExecResult replace_order(
        uint64_t order_id,
        int64_t new_price_ticks,
        uint64_t new_qty,
        uint32_t seq
    );

    void submit_stop_limit(
        uint64_t order_id,
        uint32_t trader_id,
        Side side,
        int64_t stop_price,
        int64_t limit_price,
        uint64_t qty,
        TimeInForce tif
    );

    uint32_t snapshot_l2(Side side, L2DepthEntry *out, uint32_t max_levels) const;
    bool verify_integrity() const;

    const EngineStats &stats() const { return stats_; }
    uint64_t tape_checksum() const { return XXH64_digest(tape_hasher_); }
    uint32_t active_order_count() const { return index_.size(); }
    int64_t best_bid() const { return bids_.best_price(); }
    int64_t best_ask() const { return asks_.best_price(); }
    uint32_t bid_level_count() const { return bids_.count(); }
    uint32_t ask_level_count() const { return asks_.count(); }

private:
    bool is_marketable(Side side, int64_t price_ticks) const;
    bool check_fok_liquidity(Side side, uint32_t trader_id, bool has_limit, int64_t limit_price, uint64_t need_qty) const;
    ExecResult execute_match(
        uint64_t taker_order_id,
        uint32_t taker_trader,
        Side side,
        bool has_limit,
        int64_t limit_price,
        uint64_t qty,
        TimeInForce tif,
        uint32_t seq
    );
    void trigger_stops(uint32_t seq);
    void record_trade(const TradeFill &fill);

    SlabPool<OrderNode> orders_;
    SlabPool<PriceLevel> levels_;
    OrderIndex index_;
    PriceBookSide bids_;
    PriceBookSide asks_;

    StopOrder *stops_;
    uint32_t stop_count_;
    uint32_t stop_cap_;

    StpPolicy stp_;
    uint64_t next_match_id_;
    EngineStats stats_;
    XXH64_state_t *tape_hasher_;
};

} // namespace l3
