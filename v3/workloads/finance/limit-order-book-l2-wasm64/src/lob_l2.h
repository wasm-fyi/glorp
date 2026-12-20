#ifndef LOB_L2_H
#define LOB_L2_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

typedef enum {
    SIDE_BID = 0,
    SIDE_ASK = 1
} L2Side;

typedef struct {
    int64_t price_ticks;
    uint64_t total_qty;
    uint32_t order_count;
    uint32_t last_seq;
} L2Level;

typedef struct {
    L2Level *levels;
    uint32_t count;
    uint32_t capacity;
} L2BookSide;

typedef struct {
    L2BookSide bids; /* sorted descending by price_ticks */
    L2BookSide asks; /* sorted ascending by price_ticks */
    uint64_t total_volume;
    uint64_t total_notional;
    uint64_t trade_count;
} L2OrderBook;

typedef struct {
    uint64_t filled_qty;
    uint64_t resting_qty;
    uint64_t notional;
    int64_t last_fill_px;
    uint32_t levels_crossed;
} L2ExecReport;

typedef struct {
    L2Level bids[10];
    L2Level asks[10];
    uint32_t bid_depth;
    uint32_t ask_depth;
    int64_t spread_ticks;
    double mid_price;
    double micro_price;
    double imbalance_top5;
} L2Top10Snapshot;

void l2_book_init(L2OrderBook *book, uint32_t initial_cap);
void l2_submit_limit(L2OrderBook *book, L2Side side, int64_t price_ticks, uint64_t qty, uint32_t seq, L2ExecReport *rep);
void l2_submit_market(L2OrderBook *book, L2Side side, uint64_t qty, uint32_t seq, L2ExecReport *rep);
bool l2_cancel_delta(L2OrderBook *book, L2Side side, int64_t price_ticks, uint64_t qty, uint32_t cancel_orders);
bool l2_modify_level(L2OrderBook *book, L2Side side, int64_t old_price, int64_t new_price, uint64_t qty, uint32_t seq);
void l2_snapshot_top10(const L2OrderBook *book, L2Top10Snapshot *snap);
bool l2_verify_invariants(const L2OrderBook *book);

#endif
