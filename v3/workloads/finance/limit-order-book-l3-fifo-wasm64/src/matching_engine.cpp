#include "matching_engine.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace l3 {

MatchingEngine::MatchingEngine()
    : stops_(nullptr),
      stop_count_(0),
      stop_cap_(0),
      stp_(StpPolicy::CancelAggressor),
      next_match_id_(1),
      tape_hasher_(nullptr) {
    memset(&stats_, 0, sizeof(stats_));
}

MatchingEngine::~MatchingEngine() {
    if (tape_hasher_) {
        XXH64_freeState(tape_hasher_);
        tape_hasher_ = nullptr;
    }
}

void MatchingEngine::init(StpPolicy stp_policy, uint32_t expected_orders) {
    stp_ = stp_policy;
    next_match_id_ = 1;
    memset(&stats_, 0, sizeof(stats_));
    orders_.init(expected_orders);
    levels_.init(expected_orders / 4u + 64u);
    index_.init(expected_orders * 2u);
    bids_.init(Side::Bid, 128);
    asks_.init(Side::Ask, 128);

    stop_cap_ = 64;
    stop_count_ = 0;
    stops_ = static_cast<StopOrder *>(glorp_calloc(stop_cap_, sizeof(StopOrder)));

    if (tape_hasher_) XXH64_freeState(tape_hasher_);
    tape_hasher_ = XXH64_createState();
    XXH64_reset(tape_hasher_, 0x4c334649464f4558ULL);
}

bool MatchingEngine::is_marketable(Side side, int64_t price_ticks) const {
    if (side == Side::Bid) {
        return !asks_.empty() && price_ticks >= asks_.best_price();
    }
    return !bids_.empty() && price_ticks <= bids_.best_price();
}

bool MatchingEngine::check_fok_liquidity(
    Side side,
    uint32_t trader_id,
    bool has_limit,
    int64_t limit_price,
    uint64_t need_qty
) const {
    const PriceBookSide &opp = (side == Side::Bid) ? asks_ : bids_;
    uint64_t avail = 0;

    for (uint32_t i = 0; i < opp.count(); i++) {
        int64_t px = opp.at(i).price_ticks;
        if (has_limit) {
            bool crosses = (side == Side::Bid) ? (limit_price >= px) : (limit_price <= px);
            if (!crosses) break;
        }
        const PriceLevel &lvl = levels_[opp.at(i).level_idx];
        if (stp_ == StpPolicy::None) {
            avail += lvl.total_qty;
        } else {
            uint32_t ord_idx = lvl.head;
            while (ord_idx != NULL_IDX) {
                const OrderNode &maker = orders_[ord_idx];
                if (maker.trader_id == trader_id) {
                    if (stp_ == StpPolicy::CancelAggressor) {
                        return false;
                    }
                    /* CancelResting skips maker's quantity without filling */
                } else {
                    avail += maker.rem_qty;
                }
                if (avail >= need_qty) return true;
                ord_idx = maker.next;
            }
        }
        if (avail >= need_qty) return true;
    }
    return avail >= need_qty;
}

void MatchingEngine::record_trade(const TradeFill &fill) {
    /* Hash individual fields explicitly to avoid any struct-padding ambiguity */
    XXH64_update(tape_hasher_, &fill.match_id, sizeof(fill.match_id));
    XXH64_update(tape_hasher_, &fill.maker_order_id, sizeof(fill.maker_order_id));
    XXH64_update(tape_hasher_, &fill.taker_order_id, sizeof(fill.taker_order_id));
    XXH64_update(tape_hasher_, &fill.price_ticks, sizeof(fill.price_ticks));
    XXH64_update(tape_hasher_, &fill.qty, sizeof(fill.qty));
    XXH64_update(tape_hasher_, &fill.maker_trader, sizeof(fill.maker_trader));
    XXH64_update(tape_hasher_, &fill.taker_trader, sizeof(fill.taker_trader));
    XXH64_update(tape_hasher_, &fill.seq, sizeof(fill.seq));
}

ExecResult MatchingEngine::execute_match(
    uint64_t taker_order_id,
    uint32_t taker_trader,
    Side side,
    bool has_limit,
    int64_t limit_price,
    uint64_t qty,
    TimeInForce tif,
    uint32_t seq
) {
    ExecResult res;
    memset(&res, 0, sizeof(res));
    res.status = OrderStatus::Accepted;

    PriceBookSide &opp = (side == Side::Bid) ? asks_ : bids_;
    PriceBookSide &own = (side == Side::Bid) ? bids_ : asks_;

    if (tif == TimeInForce::PostOnly && is_marketable(side, limit_price)) {
        stats_.post_only_rejected++;
        res.status = OrderStatus::RejectedPostOnly;
        return res;
    }

    if (tif == TimeInForce::FOK && !check_fok_liquidity(side, taker_trader, has_limit, limit_price, qty)) {
        stats_.fok_killed++;
        res.status = OrderStatus::KilledFok;
        return res;
    }

    uint64_t rem = qty;
    bool stp_aborted = false;

    while (rem > 0 && !opp.empty()) {
        uint32_t best_lvl_idx = opp.best_level_idx();
        int64_t best_px = levels_[best_lvl_idx].price_ticks;

        if (has_limit) {
            bool crosses = (side == Side::Bid) ? (limit_price >= best_px) : (limit_price <= best_px);
            if (!crosses) break;
        }

        uint32_t maker_idx = levels_[best_lvl_idx].head;
        while (rem > 0 && maker_idx != NULL_IDX) {
            uint32_t next_maker = orders_[maker_idx].next;
            OrderNode &maker = orders_[maker_idx];

            if (stp_ != StpPolicy::None && maker.trader_id == taker_trader) {
                stats_.stp_events++;
                res.stp_cancellations++;
                if (stp_ == StpPolicy::CancelAggressor) {
                    stp_aborted = true;
                    break;
                }
                /* CancelResting: remove resting maker order and continue FIFO scan */
                uint64_t maker_id = maker.order_id;
                opp.unlink_order(maker_idx, levels_, orders_);
                index_.erase(maker_id);
                orders_.free(maker_idx);
                stats_.orders_cancelled++;
                maker_idx = next_maker;
                continue;
            }

            uint64_t fill_qty = (rem < maker.rem_qty) ? rem : maker.rem_qty;
            rem -= fill_qty;
            maker.rem_qty -= fill_qty;
            levels_[best_lvl_idx].total_qty -= fill_qty;

            res.filled_qty += fill_qty;
            res.notional += fill_qty * static_cast<uint64_t>(best_px);
            res.trades_generated++;

            stats_.total_trades++;
            stats_.total_volume += fill_qty;
            stats_.total_notional += fill_qty * static_cast<uint64_t>(best_px);
            stats_.last_trade_price = best_px;

            TradeFill tf;
            tf.match_id = next_match_id_++;
            tf.maker_order_id = maker.order_id;
            tf.taker_order_id = taker_order_id;
            tf.price_ticks = best_px;
            tf.qty = fill_qty;
            tf.maker_trader = maker.trader_id;
            tf.taker_trader = taker_trader;
            tf.seq = seq;
            tf.taker_side = side;
            record_trade(tf);

            if (maker.rem_qty == 0) {
                uint64_t maker_id = maker.order_id;
                opp.unlink_order(maker_idx, levels_, orders_);
                index_.erase(maker_id);
                orders_.free(maker_idx);
            }
            maker_idx = next_maker;
        }

        if (stp_aborted) break;
    }

    if (stp_aborted) {
        res.status = OrderStatus::KilledStp;
        res.resting_qty = 0;
    } else if (rem == 0) {
        res.status = OrderStatus::Filled;
        res.resting_qty = 0;
    } else if (!has_limit || tif == TimeInForce::IOC) {
        res.status = (res.filled_qty > 0) ? OrderStatus::PartiallyFilled : OrderStatus::Cancelled;
        res.resting_qty = 0;
    } else {
        /* Rest remaining quantity in FIFO tail at limit_price */
        uint32_t ord_idx = orders_.alloc();
        OrderNode &ord = orders_[ord_idx];
        ord.order_id = taker_order_id;
        ord.trader_id = taker_trader;
        ord.price_ticks = limit_price;
        ord.orig_qty = qty;
        ord.rem_qty = rem;
        ord.seq = seq;
        ord.side = side;
        ord.tif = tif;

        uint32_t lvl_idx = own.get_or_create_level(limit_price, levels_);
        own.append_order(lvl_idx, ord_idx, levels_, orders_);
        index_.insert(taker_order_id, ord_idx);

        res.resting_qty = rem;
        res.status = (res.filled_qty > 0) ? OrderStatus::PartiallyFilled : OrderStatus::Accepted;
    }

    if (res.trades_generated > 0 && stop_count_ > 0) {
        trigger_stops(seq);
    }
    return res;
}

ExecResult MatchingEngine::submit_limit(
    uint64_t order_id,
    uint32_t trader_id,
    Side side,
    int64_t price_ticks,
    uint64_t qty,
    TimeInForce tif,
    uint32_t seq
) {
    stats_.orders_submitted++;
    return execute_match(order_id, trader_id, side, true, price_ticks, qty, tif, seq);
}

ExecResult MatchingEngine::submit_market(
    uint64_t order_id,
    uint32_t trader_id,
    Side side,
    uint64_t qty,
    uint32_t seq
) {
    stats_.orders_submitted++;
    return execute_match(order_id, trader_id, side, false, 0, qty, TimeInForce::IOC, seq);
}

bool MatchingEngine::cancel_order(uint64_t order_id) {
    uint32_t ord_idx = index_.find(order_id);
    if (ord_idx == NULL_IDX) return false;

    Side side = orders_[ord_idx].side;
    PriceBookSide &own = (side == Side::Bid) ? bids_ : asks_;
    own.unlink_order(ord_idx, levels_, orders_);
    index_.erase(order_id);
    orders_.free(ord_idx);
    stats_.orders_cancelled++;
    return true;
}

ExecResult MatchingEngine::replace_order(
    uint64_t order_id,
    int64_t new_price_ticks,
    uint64_t new_qty,
    uint32_t seq
) {
    uint32_t ord_idx = index_.find(order_id);
    if (ord_idx == NULL_IDX) {
        ExecResult res;
        memset(&res, 0, sizeof(res));
        res.status = OrderStatus::RejectedNotFound;
        return res;
    }

    OrderNode &ord = orders_[ord_idx];
    stats_.orders_replaced++;

    if (new_qty == 0) {
        cancel_order(order_id);
        ExecResult res;
        memset(&res, 0, sizeof(res));
        res.status = OrderStatus::Cancelled;
        return res;
    }

    /* Exchange rule: price unchanged & qty decreased -> reduce in place preserving FIFO priority */
    if (ord.price_ticks == new_price_ticks && new_qty <= ord.rem_qty) {
        uint64_t delta = ord.rem_qty - new_qty;
        ord.rem_qty = new_qty;
        levels_[ord.level_idx].total_qty -= delta;
        stats_.orders_in_place_reduced++;
        ExecResult res;
        memset(&res, 0, sizeof(res));
        res.status = OrderStatus::Accepted;
        res.resting_qty = new_qty;
        return res;
    }

    /* Price change or size increase -> cancel & re-submit losing queue priority */
    uint32_t trader = ord.trader_id;
    Side side = ord.side;
    TimeInForce tif = ord.tif;
    cancel_order(order_id);
    return execute_match(order_id, trader, side, true, new_price_ticks, new_qty, tif, seq);
}

void MatchingEngine::submit_stop_limit(
    uint64_t order_id,
    uint32_t trader_id,
    Side side,
    int64_t stop_price,
    int64_t limit_price,
    uint64_t qty,
    TimeInForce tif
) {
    if (stop_count_ == stop_cap_) {
        uint32_t new_cap = stop_cap_ * 2u;
        stops_ = static_cast<StopOrder *>(
            glorp_realloc(stops_, static_cast<size_t>(new_cap) * sizeof(StopOrder))
        );
        stop_cap_ = new_cap;
    }
    StopOrder &s = stops_[stop_count_++];
    s.order_id = order_id;
    s.trader_id = trader_id;
    s.side = side;
    s.stop_price = stop_price;
    s.limit_price = limit_price;
    s.qty = qty;
    s.tif = tif;
    s.active = 1;
}

void MatchingEngine::trigger_stops(uint32_t seq) {
    if (stats_.last_trade_price <= 0) return;
    /* Extract triggered stops first to avoid re-entrancy mutation while iterating */
    uint32_t i = 0;
    while (i < stop_count_) {
        StopOrder st = stops_[i];
        bool fire = (st.side == Side::Bid)
            ? (stats_.last_trade_price >= st.stop_price)
            : (stats_.last_trade_price <= st.stop_price);
        if (fire) {
            stops_[i] = stops_[--stop_count_];
            stats_.stops_triggered++;
            execute_match(st.order_id, st.trader_id, st.side, true, st.limit_price, st.qty, st.tif, seq);
        } else {
            i++;
        }
    }
}

uint32_t MatchingEngine::snapshot_l2(Side side, L2DepthEntry *out, uint32_t max_levels) const {
    const PriceBookSide &s = (side == Side::Bid) ? bids_ : asks_;
    uint32_t n = s.count() < max_levels ? s.count() : max_levels;
    for (uint32_t i = 0; i < n; i++) {
        const PriceLevel &lvl = levels_[s.at(i).level_idx];
        out[i].price_ticks = lvl.price_ticks;
        out[i].total_qty = lvl.total_qty;
        out[i].order_count = lvl.order_count;
        out[i].pad = 0;
    }
    return n;
}

bool MatchingEngine::verify_integrity() const {
    if (!bids_.empty() && !asks_.empty()) {
        if (bids_.best_price() >= asks_.best_price()) return false;
    }

    uint64_t counted_orders = 0;
    auto check_side = [&](const PriceBookSide &s, Side expected_side) -> bool {
        for (uint32_t i = 0; i < s.count(); i++) {
            if (i > 0) {
                int64_t prev_px = s.at(i - 1u).price_ticks;
                int64_t cur_px = s.at(i).price_ticks;
                if (expected_side == Side::Bid ? (prev_px <= cur_px) : (prev_px >= cur_px)) {
                    return false;
                }
            }
            const PriceLevel &lvl = levels_[s.at(i).level_idx];
            if (!lvl.active || lvl.order_count == 0 || lvl.total_qty == 0) return false;

            uint64_t sum_qty = 0;
            uint32_t cnt = 0;
            uint32_t prev = NULL_IDX;
            uint32_t cur = lvl.head;
            while (cur != NULL_IDX) {
                const OrderNode &ord = orders_[cur];
                if (!ord.active || ord.prev != prev || ord.side != expected_side ||
                    ord.price_ticks != lvl.price_ticks || ord.rem_qty == 0) {
                    return false;
                }
                if (index_.find(ord.order_id) != cur) return false;
                sum_qty += ord.rem_qty;
                cnt++;
                prev = cur;
                cur = ord.next;
            }
            if (prev != lvl.tail || cnt != lvl.order_count || sum_qty != lvl.total_qty) {
                return false;
            }
            counted_orders += cnt;
        }
        return true;
    };

    if (!check_side(bids_, Side::Bid)) return false;
    if (!check_side(asks_, Side::Ask)) return false;
    return counted_orders == index_.size();
}

} // namespace l3
