#include "lob_l2.h"
#include "glorp_shim.h"
#include "xxhash.h"

static inline uint64_t quant_f64(double x, double scale) {
    double s = x * scale;
    int64_t q = (s >= 0.0) ? (int64_t)(s + 0.5) : (int64_t)(s - 0.5);
    return (uint64_t)q;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x4c4f425f4c325f31ULL);

    enum { NUM_BOOKS = 4, EVENTS_PER_BOOK = 1500 };
    uint64_t rng = 0x6a09e667f3bcc909ULL;

    for (uint32_t b = 0; b < NUM_BOOKS; b++) {
        L2OrderBook book;
        l2_book_init(&book, 128);

        int64_t fair_ticks = 100000 + (int64_t)b * 25000;
        int64_t tick_step = (b == 1) ? 5 : 1;

        /* Seed initial 20-level bid/ask ladder */
        L2ExecReport rep;
        for (int32_t lvl = 1; lvl <= 20; lvl++) {
            uint64_t q_bid = 200u + (uint64_t)((lvl * 37u + b * 19u) & 255u) * 10u;
            uint64_t q_ask = 200u + (uint64_t)((lvl * 53u + b * 13u) & 255u) * 10u;
            l2_submit_limit(&book, SIDE_BID, fair_ticks - lvl * tick_step, q_bid, (uint32_t)lvl, &rep);
            l2_submit_limit(&book, SIDE_ASK, fair_ticks + lvl * tick_step, q_ask, (uint32_t)lvl, &rep);
        }

        uint32_t inv_ok = 1u;
        for (uint32_t ev = 1; ev <= EVENTS_PER_BOOK; ev++) {
            uint64_t r = glorp_splitmix64(&rng);
            /* Mean-reverting fair value drift */
            if ((r & 15u) == 0u) {
                fair_ticks += ((r & 16u) ? tick_step : -tick_step);
            }

            uint32_t op = (uint32_t)((r >> 8) % 100u);
            L2Side side = ((r >> 16) & 1u) ? SIDE_ASK : SIDE_BID;
            uint64_t qty = 50u + (((r >> 20) & 31u) * 25u);

            if (op < 55u) {
                /* Limit order: mostly passive around fair, 18% aggressive crossing */
                int64_t offset = (int64_t)((r >> 26) % 14u) - 3;
                int64_t px = (side == SIDE_BID)
                    ? (fair_ticks - offset * tick_step)
                    : (fair_ticks + offset * tick_step);
                l2_submit_limit(&book, side, px, qty, ev, &rep);
                XXH64_update(st, &rep, sizeof(rep));
            } else if (op < 78u) {
                /* Cancel / partial cancel at an existing level */
                L2BookSide *s = (side == SIDE_BID) ? &book.bids : &book.asks;
                if (s->count > 0) {
                    uint32_t idx = (uint32_t)((r >> 28) % s->count);
                    int64_t px = s->levels[idx].price_ticks;
                    l2_cancel_delta(&book, side, px, qty, 1u);
                }
            } else if (op < 90u) {
                /* Level modify (quote shift closer to touch) */
                L2BookSide *s = (side == SIDE_BID) ? &book.bids : &book.asks;
                if (s->count > 2u) {
                    uint32_t idx = 1u + (uint32_t)((r >> 28) % (s->count - 1u));
                    int64_t old_px = s->levels[idx].price_ticks;
                    int64_t new_px = (side == SIDE_BID) ? (old_px + tick_step) : (old_px - tick_step);
                    l2_modify_level(&book, side, old_px, new_px, qty, ev);
                }
            } else {
                /* Market sweep */
                l2_submit_market(&book, side, qty * 3u, ev, &rep);
                XXH64_update(st, &rep, sizeof(rep));
            }

            if ((ev & 31u) == 0u) {
                if (!l2_verify_invariants(&book)) inv_ok = 0u;
                L2Top10Snapshot snap;
                l2_snapshot_top10(&book, &snap);
                uint64_t micro_q = quant_f64(snap.micro_price, 10000.0);
                uint64_t imb_q = quant_f64(snap.imbalance_top5, 1000000.0);
                XXH64_update(st, &snap.bid_depth, sizeof(snap.bid_depth));
                XXH64_update(st, &snap.ask_depth, sizeof(snap.ask_depth));
                XXH64_update(st, &snap.spread_ticks, sizeof(snap.spread_ticks));
                XXH64_update(st, &micro_q, sizeof(micro_q));
                XXH64_update(st, &imb_q, sizeof(imb_q));
                XXH64_update(st, snap.bids, snap.bid_depth * sizeof(L2Level));
                XXH64_update(st, snap.asks, snap.ask_depth * sizeof(L2Level));
            }
        }

        XXH64_update(st, &inv_ok, sizeof(inv_ok));
        XXH64_update(st, &book.total_volume, sizeof(book.total_volume));
        XXH64_update(st, &book.total_notional, sizeof(book.total_notional));
        XXH64_update(st, &book.trade_count, sizeof(book.trade_count));
        XXH64_update(st, book.bids.levels, book.bids.count * sizeof(L2Level));
        XXH64_update(st, book.asks.levels, book.asks.count * sizeof(L2Level));
    }

    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);
    return digest;
}
