const std = @import("std");
const dc = @import("daycount.zig");
const ir = @import("ir_curve.zig");
const haz = @import("hazard_curve.zig");

pub const CdsValuation = struct {
    par_spread: f64,
    dirty_upfront_pct: f64,
    clean_upfront_pct: f64,
    accrued_pct: f64,
    rpv01: f64,
    flat_hazard: f64,
    flat_par_spread: f64,
    jtd_pct: f64,
};

pub fn priceStandardCds(
    alloc: std.mem.Allocator,
    base_date: dc.Date,
    trade_date: dc.Date,
    cash_settle_date: dc.Date,
    ir_curve: *const ir.IrCurve,
    haz_curve: *const haz.HazardCurve,
    tenor_months: i32,
    coupon_rate: f64,
    recovery: f64,
) !CdsValuation {
    const first_imm = dc.nextImmDate(trade_date);
    const mat_imm = dc.addMonths(first_imm, tenor_months);
    const sched = try dc.buildImmSchedule(alloc, base_date, trade_date, mat_imm);
    defer alloc.free(sched);

    const tmp_knots = try alloc.alloc(f64, ir_curve.times.len + haz_curve.times.len + 8);
    defer alloc.free(tmp_knots);

    const step_in_t = dc.act365f(base_date, trade_date.addDays(1));
    const legs = haz.computeLegsExact(ir_curve, haz_curve, sched, step_in_t, recovery, tmp_knots);

    // Discount factor back to cash settlement date (T+3)
    const settle_t = dc.act365f(base_date, cash_settle_date);
    const df_settle = ir_curve.discount(settle_t);
    const prot_cash = legs.prot_pv / df_settle;
    const rpv01_cash = legs.rpv01 / df_settle;

    const par_spread = prot_cash / rpv01_cash;
    const dirty_upfront = prot_cash - coupon_rate * rpv01_cash;

    // Accrued interest from previous IMM to step-in date (ACT/360)
    const prev_imm = dc.prevImmDate(trade_date);
    const accrued_dcf = dc.act360(prev_imm, trade_date.addDays(1));
    const accrued = coupon_rate * accrued_dcf;
    const clean_upfront = dirty_upfront - accrued;

    // ISDA Upfront-to-Flat-Spread inversion: solve single constant hazard rate matching clean_upfront
    var flat_t = [_]f64{ 0.0, sched[sched.len - 1].accrual_end_t };
    var flat_l = [_]f64{ 0.0, 0.02 };
    var flat_c = [_]f64{ 0.0, 0.02 * flat_t[1] };

    var lo: f64 = 1e-6;
    var hi: f64 = 4.0;
    var iter: usize = 0;
    while (iter < 60) : (iter += 1) {
        const mid = 0.5 * (lo + hi);
        flat_l[1] = mid;
        flat_c[1] = mid * flat_t[1];
        const fc = haz.HazardCurve{ .times = &flat_t, .lambdas = &flat_l, .cum_haz = &flat_c };
        const f_legs = haz.computeLegsExact(ir_curve, &fc, sched, step_in_t, recovery, tmp_knots);
        const f_dirty = (f_legs.prot_pv - coupon_rate * f_legs.rpv01) / df_settle;
        if (f_dirty < dirty_upfront) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    const flat_haz = 0.5 * (lo + hi);
    flat_l[1] = flat_haz;
    flat_c[1] = flat_haz * flat_t[1];
    const fc_final = haz.HazardCurve{ .times = &flat_t, .lambdas = &flat_l, .cum_haz = &flat_c };
    const final_legs = haz.computeLegsExact(ir_curve, &fc_final, sched, step_in_t, recovery, tmp_knots);
    const flat_par = final_legs.prot_pv / final_legs.rpv01;

    return .{
        .par_spread = par_spread,
        .dirty_upfront_pct = dirty_upfront * 100.0,
        .clean_upfront_pct = clean_upfront * 100.0,
        .accrued_pct = accrued * 100.0,
        .rpv01 = rpv01_cash,
        .flat_hazard = flat_haz,
        .flat_par_spread = flat_par,
        .jtd_pct = (1.0 - recovery - clean_upfront) * 100.0,
    };
}

/// Compute bucketed CS01 by bumping each tenor pillar by +1 bp (0.0001) and re-bootstrapping.
pub fn computeBucketedCs01(
    alloc: std.mem.Allocator,
    base_date: dc.Date,
    trade_date: dc.Date,
    cash_settle_date: dc.Date,
    ir_curve: *const ir.IrCurve,
    quotes: []const haz.CdsQuote,
    target_tenor_months: i32,
    coupon_rate: f64,
    recovery: f64,
    out_cs01: []f64,
) !void {
    const base_haz = try haz.bootstrapHazardCurve(alloc, base_date, trade_date, ir_curve, quotes, recovery);
    defer alloc.free(base_haz.times);
    defer alloc.free(base_haz.lambdas);
    defer alloc.free(base_haz.cum_haz);

    const base_val = try priceStandardCds(
        alloc,
        base_date,
        trade_date,
        cash_settle_date,
        ir_curve,
        &base_haz,
        target_tenor_months,
        coupon_rate,
        recovery,
    );

    const bumped = try alloc.alloc(haz.CdsQuote, quotes.len);
    defer alloc.free(bumped);

    for (quotes, 0..) |_, idx| {
        @memcpy(bumped, quotes);
        bumped[idx].par_spread += 0.0001; // +1 bp
        const bh = try haz.bootstrapHazardCurve(alloc, base_date, trade_date, ir_curve, bumped, recovery);
        defer alloc.free(bh.times);
        defer alloc.free(bh.lambdas);
        defer alloc.free(bh.cum_haz);

        const bv = try priceStandardCds(
            alloc,
            base_date,
            trade_date,
            cash_settle_date,
            ir_curve,
            &bh,
            target_tenor_months,
            coupon_rate,
            recovery,
        );
        out_cs01[idx] = (bv.clean_upfront_pct - base_val.clean_upfront_pct) * 100.0; // bps of notional per 1bp
    }
}
