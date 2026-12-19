#pragma once

#include <stdint.h>
#include <stddef.h>

namespace l3 {

static constexpr uint32_t NULL_IDX = 0xFFFFFFFFu;

enum class Side : uint8_t {
    Bid = 0,
    Ask = 1
};

enum class TimeInForce : uint8_t {
    GTC = 0,
    IOC = 1,
    FOK = 2,
    PostOnly = 3
};

enum class StpPolicy : uint8_t {
    None = 0,
    CancelAggressor = 1,
    CancelResting = 2
};

enum class OrderStatus : uint8_t {
    Accepted = 0,
    Filled = 1,
    PartiallyFilled = 2,
    Cancelled = 3,
    RejectedPostOnly = 4,
    KilledFok = 5,
    KilledStp = 6,
    RejectedNotFound = 7
};

struct OrderNode {
    uint64_t order_id;
    int64_t price_ticks;
    uint64_t orig_qty;
    uint64_t rem_qty;
    uint32_t trader_id;
    uint32_t seq;
    uint32_t level_idx;
    uint32_t prev;
    uint32_t next;
    uint32_t slab_next_free;
    Side side;
    TimeInForce tif;
    uint8_t active;
    uint8_t pad;
};

struct PriceLevel {
    int64_t price_ticks;
    uint64_t total_qty;
    uint32_t order_count;
    uint32_t head;
    uint32_t tail;
    uint32_t slab_next_free;
    uint8_t active;
    Side side;
    uint8_t pad[2];
};

struct StopOrder {
    uint64_t order_id;
    int64_t stop_price;
    int64_t limit_price;
    uint64_t qty;
    uint32_t trader_id;
    Side side;
    TimeInForce tif;
    uint8_t active;
    uint8_t pad;
};

struct TradeFill {
    uint64_t match_id;
    uint64_t maker_order_id;
    uint64_t taker_order_id;
    int64_t price_ticks;
    uint64_t qty;
    uint32_t maker_trader;
    uint32_t taker_trader;
    uint32_t seq;
    Side taker_side;
    uint8_t pad[3];
};

struct ExecResult {
    OrderStatus status;
    uint64_t filled_qty;
    uint64_t resting_qty;
    uint64_t notional;
    uint32_t trades_generated;
    uint32_t stp_cancellations;
};

struct L2DepthEntry {
    int64_t price_ticks;
    uint64_t total_qty;
    uint32_t order_count;
    uint32_t pad;
};

struct EngineStats {
    uint64_t orders_submitted;
    uint64_t orders_cancelled;
    uint64_t orders_replaced;
    uint64_t orders_in_place_reduced;
    uint64_t fok_killed;
    uint64_t post_only_rejected;
    uint64_t stp_events;
    uint64_t stops_triggered;
    uint64_t total_trades;
    uint64_t total_volume;
    uint64_t total_notional;
    int64_t last_trade_price;
};

} // namespace l3
