const std = @import("std");
const types = @import("types.zig");
const engine_mod = @import("engine.zig");

const NUM_SYMBOLS = types.NUM_SYMBOLS;
const Side = types.Side;
const OrderKind = types.OrderKind;
const TimeInForce = types.TimeInForce;
const StpMode = types.StpMode;
const OrderReq = types.OrderReq;
const MatchingEngine = engine_mod.MatchingEngine;

/// Static Memory64 matching engine instance (~88 MiB backing 1,048,576+ resting orders).
var g_engine: MatchingEngine = undefined;

const Rng = struct {
    state: u64,

    inline fn next(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    inline fn bounded(self: *Rng, bound: u64) u64 {
        return self.next() % bound;
    }
};

/// Base reference mid-prices (in ticks) for 16 exchange symbols.
const BASE_MIDS: [NUM_SYMBOLS]i64 = .{
    15_000, 42_500, 18_750, 9_400,
    63_200, 27_800, 11_250, 84_000,
    5_600,  31_900, 22_400, 14_100,
    48_600, 19_300, 7_850,  55_000,
};

export fn benchmark() callconv(.c) u64 {
    g_engine.reset();

    var rng = Rng{ .state = 0x5A4947_4C4F42_3634 };
    var next_order_id: u64 = 1;

    // -------------------------------------------------------------------------
    // Phase 1: Seed 1,048,576 active resting orders across 16 symbols in Memory64
    // (65,536 orders per symbol across 200 bid & 200 ask price levels, including
    // 10% iceberg orders with hidden reserves).
    // -------------------------------------------------------------------------
    const orders_per_sym: usize = 65_536; // 16 * 65,536 = 1,048,576 active resting orders!
    for (0..NUM_SYMBOLS) |sym_idx| {
        const sym: u8 = @intCast(sym_idx);
        const mid = BASE_MIDS[sym_idx];

        for (0..orders_per_sym) |k| {
            const is_bid = (k & 1) == 0;
            const side: Side = if (is_bid) .bid else .ask;
            // Concentrate depth near the touch using triangular offset distribution
            const d1: i64 = @intCast(rng.bounded(100));
            const d2: i64 = @intCast(rng.bounded(100));
            const offset = 2 + @divTrunc(d1 + d2, 2); // signed tick offset [2..101]
            const price = if (is_bid) mid - offset else mid + offset;

            const is_iceberg = (k % 10) == 0;
            const qty: u32 = if (is_iceberg)
                @intCast(500 + rng.bounded(2500))
            else
                @intCast(20 + rng.bounded(480));
            const peak: u32 = if (is_iceberg) @intCast(50 + rng.bounded(150)) else qty;

            g_engine.seedRestingOrder(.{
                .order_id = next_order_id,
                .symbol_id = sym,
                .side = side,
                .kind = if (is_iceberg) .iceberg else .limit,
                .tif = .gtc,
                .stp_mode = @enumFromInt(@as(u8, @intCast(1 + (k % 4)))),
                .firm_id = @intCast(1 + (rng.next() & 31)),
                .price = price,
                .trigger_price = 0,
                .qty = qty,
                .peak_qty = peak,
            });
            next_order_id += 1;
        }
        _ = g_engine.refreshBboCache(sym);
    }

    // Verify we genuinely hold 1,048,576 active resting orders in Memory64!
    if (g_engine.arena.live_count != 1_048_576) {
        @trap();
    }

    // -------------------------------------------------------------------------
    // Phase 2: Register resting Stop-Limit, Stop-Market, and Pegged orders
    // -------------------------------------------------------------------------
    for (0..NUM_SYMBOLS) |sym_idx| {
        const sym: u8 = @intCast(sym_idx);
        const mid = BASE_MIDS[sym_idx];

        // 32 stop orders per symbol (16 buy-stops above ask, 16 sell-stops below bid)
        for (0..32) |j| {
            const is_buy = (j & 1) == 0;
            const trig_off: i64 = @intCast(2 + (j / 2) * 2);
            const trig_px = if (is_buy) mid + trig_off else mid - trig_off;
            const is_mkt = (j % 4) == 0;
            g_engine.submitOrder(.{
                .order_id = next_order_id,
                .symbol_id = sym,
                .side = if (is_buy) .bid else .ask,
                .kind = if (is_mkt) .stop_market else .stop_limit,
                .tif = if (is_mkt) .ioc else .gtc,
                .stp_mode = .cancel_newest,
                .firm_id = @intCast(1 + (j & 15)),
                .price = if (is_buy) trig_px + 6 else trig_px - 6,
                .trigger_price = trig_px,
                .qty = @intCast(120 + rng.bounded(380)),
                .peak_qty = 0,
            });
            next_order_id += 1;
        }

        // 16 pegged orders per symbol (primary & midpoint pegs)
        for (0..16) |j| {
            const is_bid = (j & 1) == 0;
            const is_mid = (j & 2) == 0;
            g_engine.submitOrder(.{
                .order_id = next_order_id,
                .symbol_id = sym,
                .side = if (is_bid) .bid else .ask,
                .kind = if (is_mid) .peg_mid else .peg_primary,
                .tif = .gtc,
                .stp_mode = .decrement_and_cancel,
                .firm_id = @intCast(1 + (j & 15)),
                .price = if (is_bid) mid + 15 else mid - 15, // protective limit cap
                .trigger_price = 0,
                .qty = @intCast(80 + rng.bounded(220)),
                .peak_qty = 0,
            });
            next_order_id += 1;
        }
    }

    // -------------------------------------------------------------------------
    // Phase 3: Stream 120,000 live institutional order-flow events across 16 books
    // (aggressive sweeps triggering icebergs & stops, cancels, modifies, FOK/IOC,
    // STP collisions, and liquidity replenishment).
    // -------------------------------------------------------------------------
    const live_events: usize = 120_000;
    for (0..live_events) |ev| {
        const sym: u8 = @intCast(rng.next() & 15);
        const book = &g_engine.books[sym];
        const mid = if (book.best_bid_cache > 0 and book.best_ask_cache < std.math.maxInt(i64))
            @divTrunc(book.best_bid_cache + book.best_ask_cache, 2)
        else
            BASE_MIDS[sym];

        const action = rng.bounded(100);
        if (action < 22) {
            // Cancel an existing resting order via O(1) Memory64 OrderIdHashMap
            const target_id = 1 + rng.bounded(next_order_id - 1);
            _ = g_engine.cancelOrder(target_id);
        } else if (action < 36) {
            // Modify resting order quantity or price
            const target_id = 1 + rng.bounded(next_order_id - 1);
            const delta_px: i64 = @as(i64, @intCast(rng.bounded(9))) - 4; // signed [-4..+4]
            const new_qty: u32 = @intCast(30 + rng.bounded(400));
            _ = g_engine.modifyOrder(target_id, mid + delta_px, new_qty);
        } else if (action < 62) {
            // Aggressive crossing sweep (triggers fills, iceberg replenishments, STP, stop cascades)
            const is_bid = (rng.next() & 1) == 0;
            const sweep_depth: i64 = @intCast(3 + rng.bounded(12));
            const px = if (is_bid) mid + sweep_depth else mid - sweep_depth;
            const qty: u32 = @intCast(150 + rng.bounded(1800));
            const tif: TimeInForce = if ((ev & 7) == 0) .fok else if ((ev & 3) == 0) .ioc else .gtc;
            g_engine.submitOrder(.{
                .order_id = next_order_id,
                .symbol_id = sym,
                .side = if (is_bid) .bid else .ask,
                .kind = if ((ev % 13) == 0) .market else .limit,
                .tif = tif,
                .stp_mode = @enumFromInt(@as(u8, @intCast(1 + (ev % 4)))),
                .firm_id = @intCast(1 + (rng.next() & 31)),
                .price = px,
                .trigger_price = 0,
                .qty = qty,
                .peak_qty = 0,
            });
            next_order_id += 1;
        } else if (action < 78) {
            // Passive limit or iceberg liquidity replenishment near the BBO
            const is_bid = (rng.next() & 1) == 0;
            const off: i64 = @intCast(1 + rng.bounded(25));
            const px = if (is_bid) mid - off else mid + off;
            const is_ice = (ev % 5) == 0;
            const qty: u32 = if (is_ice) @intCast(600 + rng.bounded(1600)) else @intCast(50 + rng.bounded(350));
            g_engine.submitOrder(.{
                .order_id = next_order_id,
                .symbol_id = sym,
                .side = if (is_bid) .bid else .ask,
                .kind = if (is_ice) .iceberg else .limit,
                .tif = .gtc,
                .stp_mode = .cancel_oldest,
                .firm_id = @intCast(1 + (rng.next() & 31)),
                .price = px,
                .trigger_price = 0,
                .qty = qty,
                .peak_qty = if (is_ice) 100 else qty,
            });
            next_order_id += 1;
        } else if (action < 90) {
            // Intentional FOK large block probe (mix of fills and rejects)
            const is_bid = (rng.next() & 1) == 0;
            const px = if (is_bid) mid + 5 else mid - 5;
            const qty: u32 = @intCast(800 + rng.bounded(6000));
            g_engine.submitOrder(.{
                .order_id = next_order_id,
                .symbol_id = sym,
                .side = if (is_bid) .bid else .ask,
                .kind = .limit,
                .tif = .fok,
                .stp_mode = .cancel_newest,
                .firm_id = @intCast(1 + (rng.next() & 31)),
                .price = px,
                .trigger_price = 0,
                .qty = qty,
                .peak_qty = 0,
            });
            next_order_id += 1;
        } else {
            // New stop order added mid-session
            const is_bid = (rng.next() & 1) == 0;
            const trig_off: i64 = @intCast(3 + rng.bounded(10));
            const trig_px = if (is_bid) mid + trig_off else mid - trig_off;
            g_engine.submitOrder(.{
                .order_id = next_order_id,
                .symbol_id = sym,
                .side = if (is_bid) .bid else .ask,
                .kind = if ((ev & 1) == 0) .stop_limit else .stop_market,
                .tif = if ((ev & 1) == 0) .gtc else .ioc,
                .stp_mode = .cancel_both,
                .firm_id = @intCast(1 + (rng.next() & 31)),
                .price = if (is_bid) trig_px + 5 else trig_px - 5,
                .trigger_price = trig_px,
                .qty = @intCast(100 + rng.bounded(300)),
                .peak_qty = 0,
            });
            next_order_id += 1;
        }
    }

    return g_engine.finalizeDigest();
}
