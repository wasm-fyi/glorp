#include "lob_l2.h"
#include "glorp_shim.h"
#include <string.h>

static void side_init(L2BookSide *s, uint32_t cap) {
    s->capacity = cap > 16u ? cap : 16u;
    s->count = 0;
    s->levels = (L2Level *)glorp_calloc(s->capacity, sizeof(L2Level));
}

static void side_ensure_cap(L2BookSide *s, uint32_t need) {
    if (need <= s->capacity) return;
    uint32_t new_cap = s->capacity * 2u;
    while (new_cap < need) new_cap *= 2u;
    s->levels = (L2Level *)glorp_realloc(s->levels, (size_t)new_cap * sizeof(L2Level));
    s->capacity = new_cap;
}

/* Binary search returning index where price_ticks is located or should be inserted. */
static uint32_t side_lower_bound(const L2BookSide *s, L2Side side, int64_t price_ticks, bool *found) {
    uint32_t lo = 0;
    uint32_t hi = s->count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        int64_t mp = s->levels[mid].price_ticks;
        if (mp == price_ticks) {
            *found = true;
            return mid;
        }
        bool go_right = (side == SIDE_BID) ? (mp > price_ticks) : (mp < price_ticks);
        if (go_right) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    *found = false;
    return lo;
}

static void side_insert_or_add(L2BookSide *s, L2Side side, int64_t price_ticks, uint64_t qty, uint32_t orders, uint32_t seq) {
    if (qty == 0) return;
    bool found = false;
    uint32_t idx = side_lower_bound(s, side, price_ticks, &found);
    if (found) {
        s->levels[idx].total_qty += qty;
        s->levels[idx].order_count += orders;
        s->levels[idx].last_seq = seq;
        return;
    }
    side_ensure_cap(s, s->count + 1u);
    if (idx < s->count) {
        memmove(&s->levels[idx + 1u], &s->levels[idx], (size_t)(s->count - idx) * sizeof(L2Level));
    }
    s->levels[idx].price_ticks = price_ticks;
    s->levels[idx].total_qty = qty;
    s->levels[idx].order_count = orders;
    s->levels[idx].last_seq = seq;
    s->count++;
}

static void side_erase_prefix(L2BookSide *s, uint32_t consumed) {
    if (consumed == 0) return;
    if (consumed >= s->count) {
        s->count = 0;
        return;
    }
    uint32_t rem = s->count - consumed;
    memmove(&s->levels[0], &s->levels[consumed], (size_t)rem * sizeof(L2Level));
    s->count = rem;
}

static void side_erase_at(L2BookSide *s, uint32_t idx) {
    if (idx >= s->count) return;
    if (idx + 1u < s->count) {
        memmove(&s->levels[idx], &s->levels[idx + 1u], (size_t)(s->count - idx - 1u) * sizeof(L2Level));
    }
    s->count--;
}

void l2_book_init(L2OrderBook *book, uint32_t initial_cap) {
    side_init(&book->bids, initial_cap);
    side_init(&book->asks, initial_cap);
    book->total_volume = 0;
    book->total_notional = 0;
    book->trade_count = 0;
}

static void match_against_side(
    L2OrderBook *book,
    L2BookSide *opp,
    L2Side resting_side,
    bool has_limit,
    int64_t limit_price,
    uint64_t *rem_qty,
    L2ExecReport *rep
) {
    uint32_t consumed = 0;
    for (uint32_t i = 0; i < opp->count && *rem_qty > 0; i++) {
        L2Level *lvl = &opp->levels[i];
        if (has_limit) {
            bool crosses = (resting_side == SIDE_ASK)
                ? (limit_price >= lvl->price_ticks)
                : (limit_price <= lvl->price_ticks);
            if (!crosses) break;
        }
        uint64_t fill = (*rem_qty <= lvl->total_qty) ? *rem_qty : lvl->total_qty;
        *rem_qty -= fill;
        rep->filled_qty += fill;
        rep->notional += fill * (uint64_t)lvl->price_ticks;
        rep->last_fill_px = lvl->price_ticks;
        rep->levels_crossed++;

        book->total_volume += fill;
        book->total_notional += fill * (uint64_t)lvl->price_ticks;
        book->trade_count++;

        if (fill == lvl->total_qty) {
            consumed++;
        } else {
            uint64_t orig_qty = lvl->total_qty;
            lvl->total_qty -= fill;
            uint32_t est_orders = (uint32_t)((lvl->total_qty * (uint64_t)lvl->order_count + orig_qty - 1u) / orig_qty);
            lvl->order_count = est_orders > 0u ? est_orders : 1u;
            break;
        }
    }
    side_erase_prefix(opp, consumed);
}

void l2_submit_limit(L2OrderBook *book, L2Side side, int64_t price_ticks, uint64_t qty, uint32_t seq, L2ExecReport *rep) {
    memset(rep, 0, sizeof(*rep));
    uint64_t rem = qty;
    if (side == SIDE_BID) {
        match_against_side(book, &book->asks, SIDE_ASK, true, price_ticks, &rem, rep);
        if (rem > 0) {
            side_insert_or_add(&book->bids, SIDE_BID, price_ticks, rem, 1u, seq);
            rep->resting_qty = rem;
        }
    } else {
        match_against_side(book, &book->bids, SIDE_BID, true, price_ticks, &rem, rep);
        if (rem > 0) {
            side_insert_or_add(&book->asks, SIDE_ASK, price_ticks, rem, 1u, seq);
            rep->resting_qty = rem;
        }
    }
}

void l2_submit_market(L2OrderBook *book, L2Side side, uint64_t qty, uint32_t seq, L2ExecReport *rep) {
    (void)seq;
    memset(rep, 0, sizeof(*rep));
    uint64_t rem = qty;
    if (side == SIDE_BID) {
        match_against_side(book, &book->asks, SIDE_ASK, false, 0, &rem, rep);
    } else {
        match_against_side(book, &book->bids, SIDE_BID, false, 0, &rem, rep);
    }
    rep->resting_qty = 0;
}

bool l2_cancel_delta(L2OrderBook *book, L2Side side, int64_t price_ticks, uint64_t qty, uint32_t cancel_orders) {
    L2BookSide *s = (side == SIDE_BID) ? &book->bids : &book->asks;
    bool found = false;
    uint32_t idx = side_lower_bound(s, side, price_ticks, &found);
    if (!found) return false;

    if (qty >= s->levels[idx].total_qty) {
        side_erase_at(s, idx);
    } else {
        s->levels[idx].total_qty -= qty;
        if (cancel_orders >= s->levels[idx].order_count) {
            s->levels[idx].order_count = 1u;
        } else {
            s->levels[idx].order_count -= cancel_orders;
        }
    }
    return true;
}

bool l2_modify_level(L2OrderBook *book, L2Side side, int64_t old_price, int64_t new_price, uint64_t qty, uint32_t seq) {
    if (!l2_cancel_delta(book, side, old_price, qty, 1u)) {
        return false;
    }
    L2ExecReport rep;
    l2_submit_limit(book, side, new_price, qty, seq, &rep);
    return true;
}

void l2_snapshot_top10(const L2OrderBook *book, L2Top10Snapshot *snap) {
    memset(snap, 0, sizeof(*snap));
    snap->bid_depth = book->bids.count < 10u ? book->bids.count : 10u;
    snap->ask_depth = book->asks.count < 10u ? book->asks.count : 10u;

    uint64_t bid5 = 0, ask5 = 0;
    for (uint32_t i = 0; i < snap->bid_depth; i++) {
        snap->bids[i] = book->bids.levels[i];
        if (i < 5u) bid5 += snap->bids[i].total_qty;
    }
    for (uint32_t i = 0; i < snap->ask_depth; i++) {
        snap->asks[i] = book->asks.levels[i];
        if (i < 5u) ask5 += snap->asks[i].total_qty;
    }

    if (snap->bid_depth > 0 && snap->ask_depth > 0) {
        double pb = (double)snap->bids[0].price_ticks;
        double pa = (double)snap->asks[0].price_ticks;
        double qb = (double)snap->bids[0].total_qty;
        double qa = (double)snap->asks[0].total_qty;
        snap->spread_ticks = snap->asks[0].price_ticks - snap->bids[0].price_ticks;
        snap->mid_price = 0.5 * (pb + pa);
        snap->micro_price = (qb + qa > 0.0) ? ((pb * qa + pa * qb) / (qb + qa)) : snap->mid_price;
    }
    snap->imbalance_top5 = (bid5 + ask5 > 0)
        ? ((double)((int64_t)bid5 - (int64_t)ask5) / (double)(bid5 + ask5))
        : 0.0;
}

bool l2_verify_invariants(const L2OrderBook *book) {
    for (uint32_t i = 1; i < book->bids.count; i++) {
        if (book->bids.levels[i - 1u].price_ticks <= book->bids.levels[i].price_ticks) return false;
        if (book->bids.levels[i].total_qty == 0) return false;
    }
    for (uint32_t i = 1; i < book->asks.count; i++) {
        if (book->asks.levels[i - 1u].price_ticks >= book->asks.levels[i].price_ticks) return false;
        if (book->asks.levels[i].total_qty == 0) return false;
    }
    if (book->bids.count > 0 && book->asks.count > 0) {
        if (book->bids.levels[0].price_ticks >= book->asks.levels[0].price_ticks) return false;
    }
    return true;
}
