#include "feed_sim.hpp"
#include "matching_engine.hpp"
#include "glorp_shim.h"

namespace l3 {

struct LiveOrderTracker {
    uint64_t order_id;
    int64_t price_ticks;
    uint64_t qty;
    Side side;
};

static uint64_t hash_l2_depth(const L2DepthEntry *entries, uint32_t count, uint64_t h) {
    for (uint32_t i = 0; i < count; i++) {
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(entries[i].price_ticks));
        h = glorp_fnv1a64_u64(h, entries[i].total_qty);
        h = glorp_fnv1a64_u64(h, entries[i].order_count);
    }
    return h;
}

uint64_t run_exchange_simulation(uint32_t venue_idx, uint64_t seed) {
    uint64_t rng = seed ^ (static_cast<uint64_t>(venue_idx) * 0x9e3779b97f4a7c15ULL);

    MatchingEngine engine;
    StpPolicy policy = (venue_idx == 1) ? StpPolicy::CancelResting : StpPolicy::CancelAggressor;
    engine.init(policy, 2048);

    constexpr uint32_t TRACK_CAP = 1024;
    LiveOrderTracker *live = static_cast<LiveOrderTracker *>(
        glorp_calloc(TRACK_CAP, sizeof(LiveOrderTracker))
    );
    uint32_t live_cnt = 0;

    int64_t fair_px = 50000 + static_cast<int64_t>(venue_idx) * 20000;
    uint64_t next_oid = 1000000ULL * static_cast<uint64_t>(venue_idx + 1u);
    uint64_t h = glorp_fnv1a64_init();
    uint32_t seq = 1;

    /* 1. Seed initial 30-level multi-trader L3 book */
    for (int32_t lvl = 1; lvl <= 30; lvl++) {
        for (uint32_t q = 0; q < 3; q++) {
            uint64_t bid_qty = 100u + ((glorp_splitmix64(&rng) & 15u) * 25u);
            uint64_t ask_qty = 100u + ((glorp_splitmix64(&rng) & 15u) * 25u);
            uint32_t tb = 1u + ((lvl + q) % 12u);
            uint32_t ta = 1u + ((lvl + q + 5u) % 12u);
            uint64_t ob = next_oid++;
            uint64_t oa = next_oid++;

            ExecResult rb = engine.submit_limit(ob, tb, Side::Bid, fair_px - lvl, bid_qty, TimeInForce::GTC, seq++);
            if (rb.resting_qty > 0 && live_cnt < TRACK_CAP) {
                live[live_cnt++] = { ob, fair_px - lvl, rb.resting_qty, Side::Bid };
            }
            ExecResult ra = engine.submit_limit(oa, ta, Side::Ask, fair_px + lvl, ask_qty, TimeInForce::GTC, seq++);
            if (ra.resting_qty > 0 && live_cnt < TRACK_CAP) {
                live[live_cnt++] = { oa, fair_px + lvl, ra.resting_qty, Side::Ask };
            }
        }
    }

    /* 2. Drive 5,200 L3 order-flow events per venue */
    uint32_t integrity_ok = 1u;
    constexpr uint32_t NUM_EVENTS = 5200;

    for (uint32_t ev = 0; ev < NUM_EVENTS; ev++) {
        uint64_t r = glorp_splitmix64(&rng);
        if ((r & 31u) == 0u) {
            fair_px += ((r & 32u) ? 1 : -1);
        }

        uint32_t op = static_cast<uint32_t>((r >> 8) % 100u);
        uint32_t trader = 1u + static_cast<uint32_t>((r >> 16) % 12u);
        Side side = ((r >> 20) & 1u) ? Side::Ask : Side::Bid;
        uint64_t qty = 25u + (((r >> 22) & 31u) * 25u);

        if (op < 44u || live_cnt < 48u) {
            /* GTC Limit order around touch */
            int64_t off = static_cast<int64_t>((r >> 28) % 18u) - 4;
            int64_t px = (side == Side::Bid) ? (fair_px - off) : (fair_px + off);
            uint64_t oid = next_oid++;
            ExecResult res = engine.submit_limit(oid, trader, side, px, qty, TimeInForce::GTC, seq++);
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(res.status));
            h = glorp_fnv1a64_u64(h, res.filled_qty);
            if (res.resting_qty > 0 && live_cnt < TRACK_CAP) {
                live[live_cnt++] = { oid, px, res.resting_qty, side };
            }
        } else if (op < 56u) {
            /* IOC aggressive sweep */
            int64_t px = (side == Side::Bid) ? (fair_px + 5) : (fair_px - 5);
            ExecResult res = engine.submit_limit(next_oid++, trader, side, px, qty * 2u, TimeInForce::IOC, seq++);
            h = glorp_fnv1a64_u64(h, res.filled_qty);
            h = glorp_fnv1a64_u64(h, res.trades_generated);
        } else if (op < 64u) {
            /* FOK block order (tests pre-match liquidity & atomic all-or-nothing) */
            int64_t px = (side == Side::Bid) ? (fair_px + 4) : (fair_px - 4);
            uint64_t block_qty = 150u + (((r >> 30) & 63u) * 50u);
            ExecResult res = engine.submit_limit(next_oid++, trader, side, px, block_qty, TimeInForce::FOK, seq++);
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(res.status));
            h = glorp_fnv1a64_u64(h, res.notional);
        } else if (op < 72u) {
            /* Post-Only maker quote (tight inside/at touch) */
            int64_t off = static_cast<int64_t>((r >> 32) % 4u) - 1;
            int64_t px = (side == Side::Bid) ? (fair_px - off) : (fair_px + off);
            uint64_t oid = next_oid++;
            ExecResult res = engine.submit_limit(oid, trader, side, px, qty, TimeInForce::PostOnly, seq++);
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(res.status));
            if (res.resting_qty > 0 && live_cnt < TRACK_CAP) {
                live[live_cnt++] = { oid, px, res.resting_qty, side };
            }
        } else if (op < 84u && live_cnt > 0u) {
            /* O(1) mid-queue cancel */
            uint32_t idx = static_cast<uint32_t>((r >> 24) % live_cnt);
            uint64_t oid = live[idx].order_id;
            bool ok = engine.cancel_order(oid);
            h = glorp_fnv1a64_u64(h, ok ? 1u : 0u);
            live[idx] = live[--live_cnt];
        } else if (op < 94u && live_cnt > 0u) {
            /* Replace / Amend: 50% in-place qty reduce, 50% price re-peg */
            uint32_t idx = static_cast<uint32_t>((r >> 24) % live_cnt);
            LiveOrderTracker &t = live[idx];
            bool reduce_only = ((r >> 36) & 1u) != 0 && t.qty > 25u;
            int64_t new_px = reduce_only ? t.price_ticks : (t.price_ticks + ((t.side == Side::Bid) ? 2 : -2));
            uint64_t new_qty = reduce_only ? (t.qty / 2u) : (t.qty + 50u);
            ExecResult res = engine.replace_order(t.order_id, new_px, new_qty, seq++);
            h = glorp_fnv1a64_u64(h, res.resting_qty);
            if (res.resting_qty > 0) {
                t.price_ticks = new_px;
                t.qty = res.resting_qty;
            } else {
                live[idx] = live[--live_cnt];
            }
        } else if (op < 98u) {
            /* Market order sweep */
            ExecResult res = engine.submit_market(next_oid++, trader, side, qty * 3u, seq++);
            h = glorp_fnv1a64_u64(h, res.filled_qty);
            h = glorp_fnv1a64_u64(h, res.notional);
        } else {
            /* Stop-limit order */
            int64_t stop_px = (side == Side::Bid) ? (fair_px + 3) : (fair_px - 3);
            int64_t lim_px = (side == Side::Bid) ? (stop_px + 4) : (stop_px - 4);
            engine.submit_stop_limit(next_oid++, trader, side, stop_px, lim_px, qty, TimeInForce::IOC);
        }

        if ((ev & 127u) == 0u) {
            if (!engine.verify_integrity()) integrity_ok = 0u;
            L2DepthEntry bids[8];
            L2DepthEntry asks[8];
            uint32_t nb = engine.snapshot_l2(Side::Bid, bids, 8);
            uint32_t na = engine.snapshot_l2(Side::Ask, asks, 8);
            h = hash_l2_depth(bids, nb, h);
            h = hash_l2_depth(asks, na, h);
        }
    }

    if (!engine.verify_integrity()) integrity_ok = 0u;

    const EngineStats &st = engine.stats();
    h = glorp_fnv1a64_u64(h, integrity_ok);
    h = glorp_fnv1a64_u64(h, engine.tape_checksum());
    h = glorp_fnv1a64_u64(h, st.orders_submitted);
    h = glorp_fnv1a64_u64(h, st.orders_cancelled);
    h = glorp_fnv1a64_u64(h, st.orders_replaced);
    h = glorp_fnv1a64_u64(h, st.orders_in_place_reduced);
    h = glorp_fnv1a64_u64(h, st.fok_killed);
    h = glorp_fnv1a64_u64(h, st.post_only_rejected);
    h = glorp_fnv1a64_u64(h, st.stp_events);
    h = glorp_fnv1a64_u64(h, st.stops_triggered);
    h = glorp_fnv1a64_u64(h, st.total_trades);
    h = glorp_fnv1a64_u64(h, st.total_volume);
    h = glorp_fnv1a64_u64(h, st.total_notional);
    h = glorp_fnv1a64_u64(h, engine.active_order_count());

    return h;
}

} // namespace l3
