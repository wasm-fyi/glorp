const std = @import("std");
const dc = @import("daycount.zig");
const ir = @import("ir_curve.zig");
const haz = @import("hazard_curve.zig");
const pricer = @import("isda_pricer.zig");

var g_heap: [262144]u8 align(16) = undefined;

fn hashF64(h: *std.hash.Fnv1a_64, v: f64, scale: f64) void {
    // Uses nontrapping saturating float-to-int + integer hashing
    const q: i64 = @intFromFloat(@round(v * scale));
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(i64, &bytes, q, .little);
    h.update(&bytes);
}

const CreditScenario = struct {
    trade_date: dc.Date,
    recovery: f64,
    coupon: f64,
    ir_shift: f64,
    spreads_bps: [8]f64,
};

fn runScenario(
    alloc: std.mem.Allocator,
    scen: CreditScenario,
    h: *std.hash.Fnv1a_64,
) !bool {
    const base_date = scen.trade_date;
    const settle_date = base_date.addDays(3).adjustFollowing();

    const base_ir_insts = [_]ir.RateInstrument{
        .{ .kind = .deposit, .months = 1, .rate = 0.0435 + scen.ir_shift },
        .{ .kind = .deposit, .months = 3, .rate = 0.0442 + scen.ir_shift },
        .{ .kind = .deposit, .months = 6, .rate = 0.0448 + scen.ir_shift },
        .{ .kind = .deposit, .months = 12, .rate = 0.0438 + scen.ir_shift },
        .{ .kind = .swap, .months = 24, .rate = 0.0415 + scen.ir_shift },
        .{ .kind = .swap, .months = 36, .rate = 0.0405 + scen.ir_shift },
        .{ .kind = .swap, .months = 60, .rate = 0.0402 + scen.ir_shift },
        .{ .kind = .swap, .months = 84, .rate = 0.0408 + scen.ir_shift },
        .{ .kind = .swap, .months = 120, .rate = 0.0418 + scen.ir_shift },
        .{ .kind = .swap, .months = 240, .rate = 0.0428 + scen.ir_shift },
    };

    const ir_curve = try ir.bootstrapIrCurve(alloc, base_date, &base_ir_insts);
    defer alloc.free(ir_curve.times);
    defer alloc.free(ir_curve.fwds);
    defer alloc.free(ir_curve.cum_int);

    const tenors = [_]i32{ 6, 12, 24, 36, 60, 84, 120, 240 };
    var quotes: [8]haz.CdsQuote = undefined;
    for (tenors, 0..) |m, i| {
        quotes[i] = .{ .months = m, .par_spread = scen.spreads_bps[i] * 0.0001 };
    }

    const haz_curve = try haz.bootstrapHazardCurve(alloc, base_date, scen.trade_date, &ir_curve, &quotes, scen.recovery);
    defer alloc.free(haz_curve.times);
    defer alloc.free(haz_curve.lambdas);
    defer alloc.free(haz_curve.cum_haz);

    // Verify survival probabilities are strictly positive and decreasing
    for (1..haz_curve.times.len) |i| {
        if (haz_curve.lambdas[i] <= 0.0 or !std.math.isFinite(haz_curve.lambdas[i])) return false;
        const s_prev = haz_curve.survival(haz_curve.times[i - 1]);
        const s_cur = haz_curve.survival(haz_curve.times[i]);
        if (s_cur >= s_prev or s_cur <= 0.0) return false;
        hashF64(h, haz_curve.lambdas[i], 1e8);
    }

    // Price 5Y and 10Y SNAC contracts + check par-spread roundtrip at all pillars
    for (quotes) |q| {
        const val = try pricer.priceStandardCds(
            alloc,
            base_date,
            scen.trade_date,
            settle_date,
            &ir_curve,
            &haz_curve,
            q.months,
            scen.coupon,
            scen.recovery,
        );
        if (@abs(val.par_spread - q.par_spread) > 1e-8) return false;
        hashF64(h, val.clean_upfront_pct, 1e6);
        hashF64(h, val.flat_hazard, 1e8);
        hashF64(h, val.flat_par_spread, 1e8);
        hashF64(h, val.jtd_pct, 1e6);
    }

    // Compute full bucketed CS01 ladder for the 5Y contract (60M)
    var cs01: [8]f64 = undefined;
    try pricer.computeBucketedCs01(
        alloc,
        base_date,
        scen.trade_date,
        settle_date,
        &ir_curve,
        &quotes,
        60,
        scen.coupon,
        scen.recovery,
        &cs01,
    );
    for (cs01) |v| {
        hashF64(h, v, 1e6);
    }

    return true;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap);
    const alloc = fba.allocator();
    var h = std.hash.Fnv1a_64.init();

    const scenarios = [_]CreditScenario{
        // 1. IG Tightening upward-sloping curve (100 bps SNAC)
        .{
            .trade_date = .{ .year = 2026, .month = 4, .day = 15 },
            .recovery = 0.40,
            .coupon = 0.0100,
            .ir_shift = 0.0,
            .spreads_bps = .{ 28.0, 36.0, 48.0, 62.0, 88.0, 108.0, 126.0, 145.0 },
        },
        // 2. Crossover / BB credit (500 bps SNAC)
        .{
            .trade_date = .{ .year = 2026, .month = 6, .day = 18 },
            .recovery = 0.40,
            .coupon = 0.0500,
            .ir_shift = 0.005,
            .spreads_bps = .{ 165.0, 195.0, 240.0, 285.0, 345.0, 390.0, 425.0, 455.0 },
        },
        // 3. Distressed inverted credit curve
        .{
            .trade_date = .{ .year = 2026, .month = 9, .day = 21 },
            .recovery = 0.35,
            .coupon = 0.0500,
            .ir_shift = -0.008,
            .spreads_bps = .{ 1450.0, 1320.0, 1180.0, 1040.0, 920.0, 840.0, 780.0, 720.0 },
        },
        // 4. Sovereign / EM lower recovery (25%)
        .{
            .trade_date = .{ .year = 2026, .month = 12, .day = 10 },
            .recovery = 0.25,
            .coupon = 0.0100,
            .ir_shift = 0.012,
            .spreads_bps = .{ 95.0, 115.0, 148.0, 182.0, 235.0, 275.0, 310.0, 340.0 },
        },
    };

    for (scenarios, 0..) |sc, idx| {
        const ok = runScenario(alloc, sc, &h) catch return 0xDEAD0000 | @as(u64, idx);
        if (!ok) return 0xBEEF0000 | @as(u64, idx);
    }

    return h.final();
}
