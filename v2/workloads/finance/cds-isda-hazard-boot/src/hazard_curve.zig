const std = @import("std");
const dc = @import("daycount.zig");
const ir = @import("ir_curve.zig");

pub const CdsQuote = struct {
    months: i32,
    par_spread: f64, // decimal e.g. 0.0120 for 120 bps
};

pub const HazardCurve = struct {
    times: []f64, // times[0] = 0
    lambdas: []f64, // lambdas[k] constant on (times[k-1], times[k]]
    cum_haz: []f64,

    pub fn survival(self: *const HazardCurve, t: f64) f64 {
        if (t <= 0.0) return 1.0;
        const n = self.times.len;
        if (n <= 1) return 1.0;
        var idx: usize = 0;
        while (idx + 1 < n and self.times[idx + 1] < t) : (idx += 1) {}
        if (idx + 1 >= n) {
            const dt = t - self.times[n - 1];
            return @exp(-(self.cum_haz[n - 1] + self.lambdas[n - 1] * dt));
        }
        const dt = t - self.times[idx];
        return @exp(-(self.cum_haz[idx] + self.lambdas[idx + 1] * dt));
    }

    pub fn hazardRateAt(self: *const HazardCurve, t: f64) f64 {
        const n = self.times.len;
        if (n <= 1) return self.lambdas[0];
        var idx: usize = 1;
        while (idx < n) : (idx += 1) {
            if (t <= self.times[idx] + 1e-12) return self.lambdas[idx];
        }
        return self.lambdas[n - 1];
    }
};

pub const LegPVs = struct {
    prot_pv: f64,
    rpv01: f64,
};

/// Exact analytical ISDA integration of Protection PV and Risky Annuity (RPV01)
/// over the combined knot grid of the piecewise-constant IR curve and Hazard curve.
pub fn computeLegsExact(
    ir_curve: *const ir.IrCurve,
    haz_curve: *const HazardCurve,
    schedule: []const dc.CouponPeriod,
    step_in_t: f64,
    recovery: f64,
    tmp_knots: []f64,
) LegPVs {
    if (schedule.len == 0) return .{ .prot_pv = 0.0, .rpv01 = 0.0 };
    const t_end = schedule[schedule.len - 1].accrual_end_t;

    // 1. Collect merged knot grid in [step_in_t, t_end]
    var k_len: usize = 0;
    tmp_knots[k_len] = step_in_t;
    k_len += 1;
    tmp_knots[k_len] = t_end;
    k_len += 1;

    for (ir_curve.times) |t| {
        if (t > step_in_t + 1e-12 and t < t_end - 1e-12) {
            tmp_knots[k_len] = t;
            k_len += 1;
        }
    }
    for (haz_curve.times) |t| {
        if (t > step_in_t + 1e-12 and t < t_end - 1e-12) {
            tmp_knots[k_len] = t;
            k_len += 1;
        }
    }

    const knots = tmp_knots[0..k_len];
    std.sort.pdq(f64, knots, {}, std.sort.asc(f64));

    // Deduplicate knots
    var uniq_len: usize = 1;
    for (knots[1..]) |v| {
        if (v - knots[uniq_len - 1] > 1e-11) {
            knots[uniq_len] = v;
            uniq_len += 1;
        }
    }
    const uk = knots[0..uniq_len];

    // 2. Exact protection leg integral over piecewise constant (r, lambda) intervals
    var prot_integral: f64 = 0.0;
    var p_prev = ir_curve.discount(uk[0]);
    var q_prev = haz_curve.survival(uk[0]);
    var i: usize = 0;
    while (i + 1 < uk.len) : (i += 1) {
        const a = uk[i];
        const b = uk[i + 1];
        const mid = 0.5 * (a + b);
        const r = ir_curve.forwardRateAt(mid);
        const h = haz_curve.hazardRateAt(mid);
        const p_next = ir_curve.discount(b);
        const q_next = haz_curve.survival(b);
        const rh = r + h;
        const dt = b - a;
        if (@abs(rh * dt) < 1e-6) {
            const x = rh * dt;
            prot_integral += h * p_prev * q_prev * dt * (1.0 - 0.5 * x + (x * x) / 6.0);
        } else {
            prot_integral += (h / rh) * (p_prev * q_prev - p_next * q_next);
        }
        p_prev = p_next;
        q_prev = q_next;
    }

    // 3. Risky annuity: scheduled coupons + exact accrued-on-default integral
    var rpv01: f64 = 0.0;
    for (schedule) |cp| {
        if (cp.accrual_end_t <= step_in_t) continue;
        const df_pay = ir_curve.discount(cp.pay_t);
        const q_end = haz_curve.survival(cp.accrual_end_t);
        rpv01 += cp.dcf * df_pay * q_end;

        // Accrued-on-default over [max(step_in_t, cp.accrual_start_t), cp.accrual_end_t]
        const s0 = @max(step_in_t, cp.accrual_start_t);
        const s1 = cp.accrual_end_t;
        const denom = cp.accrual_end_t - cp.accrual_start_t;
        if (denom <= 1e-12 or s1 <= s0) continue;

        // Integrate ((t - cp.accrual_start_t) / denom) * P(t) * h(t) * Q(t) dt over sub-intervals
        var a = s0;
        var k_idx: usize = 0;
        while (k_idx < uk.len and uk[k_idx] <= s0 + 1e-12) : (k_idx += 1) {}
        while (a < s1 - 1e-12) {
            const b = if (k_idx < uk.len and uk[k_idx] < s1) uk[k_idx] else s1;
            const mid = 0.5 * (a + b);
            const r = ir_curve.forwardRateAt(mid);
            const h = haz_curve.hazardRateAt(mid);
            const rh = r + h;
            const dt = b - a;
            const pa_qa = ir_curve.discount(a) * haz_curve.survival(a);
            const pb_qb = ir_curve.discount(b) * haz_curve.survival(b);
            const w0 = a - cp.accrual_start_t;
            const w1 = b - cp.accrual_start_t;

            var sub_acc: f64 = 0.0;
            if (@abs(rh * dt) < 1e-5) {
                const x = rh * dt;
                const j0 = dt * (1.0 - 0.5 * x + (x * x) / 6.0);
                const j1 = dt * dt * (0.5 - x / 3.0 + (x * x) / 8.0);
                sub_acc = h * pa_qa * (w0 * j0 + j1);
            } else {
                const term_a = pa_qa * (w0 + 1.0 / rh);
                const term_b = pb_qb * (w1 + 1.0 / rh);
                sub_acc = (h / rh) * (term_a - term_b);
            }
            rpv01 += cp.dcf * (sub_acc / denom);

            a = b;
            k_idx += 1;
        }
    }

    return .{
        .prot_pv = (1.0 - recovery) * prot_integral,
        .rpv01 = rpv01,
    };
}

const HazBootCtx = struct {
    ir_curve: *const ir.IrCurve,
    times: []f64,
    lambdas: []f64,
    cum_haz: []f64,
    k_idx: usize,
    schedule: []const dc.CouponPeriod,
    step_in_t: f64,
    recovery: f64,
    par_spread: f64,
    tmp_knots: []f64,
};

fn hazardObjective(ctx: HazBootCtx, cand_lam: f64) f64 {
    ctx.lambdas[ctx.k_idx] = cand_lam;
    const dt = ctx.times[ctx.k_idx] - ctx.times[ctx.k_idx - 1];
    ctx.cum_haz[ctx.k_idx] = ctx.cum_haz[ctx.k_idx - 1] + cand_lam * dt;
    const hc = HazardCurve{
        .times = ctx.times[0 .. ctx.k_idx + 1],
        .lambdas = ctx.lambdas[0 .. ctx.k_idx + 1],
        .cum_haz = ctx.cum_haz[0 .. ctx.k_idx + 1],
    };
    const legs = computeLegsExact(ctx.ir_curve, &hc, ctx.schedule, ctx.step_in_t, ctx.recovery, ctx.tmp_knots);
    return legs.prot_pv - ctx.par_spread * legs.rpv01;
}

fn solveHazardRoot(ctx: HazBootCtx) f64 {
    var lo: f64 = 1e-6;
    var hi: f64 = 2.0;
    var flo = hazardObjective(ctx, lo);
    var fhi = hazardObjective(ctx, hi);
    if (flo * fhi > 0.0) {
        hi = 8.0;
        fhi = hazardObjective(ctx, hi);
    }
    var iter: usize = 0;
    while (iter < 64) : (iter += 1) {
        const mid = 0.5 * (lo + hi);
        const fmid = hazardObjective(ctx, mid);
        if (@abs(hi - lo) < 1e-13 * (1.0 + @abs(mid)) or @abs(fmid) < 1e-14) {
            return mid;
        }
        if (flo * fmid <= 0.0) {
            hi = mid;
            fhi = fmid;
        } else {
            lo = mid;
            flo = fmid;
        }
    }
    return 0.5 * (lo + hi);
}

pub fn bootstrapHazardCurve(
    alloc: std.mem.Allocator,
    base_date: dc.Date,
    trade_date: dc.Date,
    ir_curve: *const ir.IrCurve,
    quotes: []const CdsQuote,
    recovery: f64,
) !HazardCurve {
    const count = quotes.len + 1;
    var times = try alloc.alloc(f64, count);
    var lambdas = try alloc.alloc(f64, count);
    var cum_haz = try alloc.alloc(f64, count);
    const tmp_knots = try alloc.alloc(f64, ir_curve.times.len + count + 8);
    defer alloc.free(tmp_knots);

    times[0] = 0.0;
    lambdas[0] = 0.0;
    cum_haz[0] = 0.0;

    const first_imm = dc.nextImmDate(trade_date);
    const step_in_t = dc.act365f(base_date, trade_date.addDays(1));

    for (quotes, 0..) |q, idx| {
        const k = idx + 1;
        const mat_imm = dc.addMonths(first_imm, q.months);
        const sched = try dc.buildImmSchedule(alloc, base_date, trade_date, mat_imm);
        defer alloc.free(sched);

        const t_mat = sched[sched.len - 1].accrual_end_t;
        times[k] = t_mat;

        const ctx = HazBootCtx{
            .ir_curve = ir_curve,
            .times = times,
            .lambdas = lambdas,
            .cum_haz = cum_haz,
            .k_idx = k,
            .schedule = sched,
            .step_in_t = step_in_t,
            .recovery = recovery,
            .par_spread = q.par_spread,
            .tmp_knots = tmp_knots,
        };
        const lam = solveHazardRoot(ctx);
        lambdas[k] = lam;
        cum_haz[k] = cum_haz[k - 1] + lam * (times[k] - times[k - 1]);
    }

    return .{
        .times = times,
        .lambdas = lambdas,
        .cum_haz = cum_haz,
    };
}
