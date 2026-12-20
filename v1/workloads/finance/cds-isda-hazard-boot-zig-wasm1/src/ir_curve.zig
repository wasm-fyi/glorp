const std = @import("std");
const dc = @import("daycount.zig");

pub const RateInstrument = struct {
    kind: enum { deposit, swap },
    months: i32,
    rate: f64,
};

/// Piecewise-constant forward interest rate discount curve.
/// On interval [times[i-1], times[i]], forward rate is fwds[i] (times[0] = 0).
pub const IrCurve = struct {
    times: []f64,
    fwds: []f64,
    cum_int: []f64,

    pub fn discount(self: *const IrCurve, t: f64) f64 {
        if (t <= 0.0) return 1.0;
        const n = self.times.len;
        if (n == 0) return 1.0;
        var idx: usize = 0;
        while (idx + 1 < n and self.times[idx + 1] < t) : (idx += 1) {}
        if (idx + 1 >= n) {
            const dt = t - self.times[n - 1];
            return @exp(-(self.cum_int[n - 1] + self.fwds[n - 1] * dt));
        }
        const dt = t - self.times[idx];
        return @exp(-(self.cum_int[idx] + self.fwds[idx + 1] * dt));
    }

    pub fn forwardRateAt(self: *const IrCurve, t: f64) f64 {
        const n = self.times.len;
        if (n <= 1) return self.fwds[0];
        var idx: usize = 1;
        while (idx < n) : (idx += 1) {
            if (t <= self.times[idx] + 1e-12) return self.fwds[idx];
        }
        return self.fwds[n - 1];
    }
};

fn brentSolve(comptime Ctx: type, ctx: Ctx, func: *const fn (Ctx, f64) f64, lo_in: f64, hi_in: f64) f64 {
    var a = lo_in;
    var b = hi_in;
    var fa = func(ctx, a);
    var fb = func(ctx, b);
    if (fa * fb > 0.0) {
        return 0.5 * (a + b);
    }
    var c = a;
    var fc = fa;
    var d = b - a;
    var e = d;

    var iter: usize = 0;
    while (iter < 80) : (iter += 1) {
        if (fb * fc > 0.0) {
            c = a;
            fc = fa;
            d = b - a;
            e = d;
        }
        if (@abs(fc) < @abs(fb)) {
            a = b;
            b = c;
            c = a;
            fa = fb;
            fb = fc;
            fc = fa;
        }
        const tol = 1e-13 * @abs(b) + 1e-13;
        const m = 0.5 * (c - b);
        if (@abs(m) <= tol or fb == 0.0) return b;

        if (@abs(e) >= tol and @abs(fa) > @abs(fb)) {
            const s = fb / fa;
            var p: f64 = undefined;
            var q: f64 = undefined;
            if (a == c) {
                p = 2.0 * m * s;
                q = 1.0 - s;
            } else {
                q = fa / fc;
                const r = fb / fc;
                p = s * (2.0 * m * q * (q - r) - (b - a) * (r - 1.0));
                q = (q - 1.0) * (r - 1.0) * (s - 1.0);
            }
            if (p > 0.0) q = -q else p = -p;
            const s_min = @min(3.0 * m * q - @abs(tol * q), @abs(e * q));
            if (2.0 * p < s_min) {
                e = d;
                d = p / q;
            } else {
                d = m;
                e = d;
            }
        } else {
            d = m;
            e = d;
        }
        a = b;
        fa = fb;
        if (@abs(d) > tol) {
            b += d;
        } else {
            b += if (m > 0.0) tol else -tol;
        }
        fb = func(ctx, b);
    }
    return b;
}

const SwapBootCtx = struct {
    times: []const f64,
    fwds: []const f64,
    cum_int: []const f64,
    k_idx: usize,
    swap_pay_times: []const f64,
    swap_dcfs: []const f64,
    par_rate: f64,
};

fn evalDiscountWithCandidate(ctx: SwapBootCtx, t: f64, cand_fwd: f64) f64 {
    const prev_t = ctx.times[ctx.k_idx - 1];
    if (t <= prev_t) {
        var i: usize = 0;
        while (i + 1 < ctx.k_idx and ctx.times[i + 1] < t) : (i += 1) {}
        return @exp(-(ctx.cum_int[i] + ctx.fwds[i + 1] * (t - ctx.times[i])));
    }
    return @exp(-(ctx.cum_int[ctx.k_idx - 1] + cand_fwd * (t - prev_t)));
}

fn swapObjective(ctx: SwapBootCtx, cand_fwd: f64) f64 {
    var annuity: f64 = 0.0;
    for (ctx.swap_pay_times, ctx.swap_dcfs) |pt, dcf| {
        annuity += dcf * evalDiscountWithCandidate(ctx, pt, cand_fwd);
    }
    const df_end = evalDiscountWithCandidate(ctx, ctx.swap_pay_times[ctx.swap_pay_times.len - 1], cand_fwd);
    // Floating leg PV = 1 - DF(T_n); Fixed leg PV = par_rate * annuity
    return (1.0 - df_end) - ctx.par_rate * annuity;
}

pub fn bootstrapIrCurve(
    alloc: std.mem.Allocator,
    base_date: dc.Date,
    instruments: []const RateInstrument,
) !IrCurve {
    const count = instruments.len + 1;
    var times = try alloc.alloc(f64, count);
    var fwds = try alloc.alloc(f64, count);
    var cum_int = try alloc.alloc(f64, count);

    times[0] = 0.0;
    fwds[0] = 0.0;
    cum_int[0] = 0.0;

    for (instruments, 0..) |inst, idx| {
        const k = idx + 1;
        const mat_date = dc.addMonths(base_date, inst.months).adjustModifiedFollowing();
        const t_mat = dc.act365f(base_date, mat_date);
        times[k] = t_mat;
        const dt = t_mat - times[k - 1];

        if (inst.kind == .deposit) {
            const dcf = dc.act360(base_date, mat_date);
            const df = 1.0 / (1.0 + inst.rate * dcf);
            const target_int = -@log(df);
            fwds[k] = (target_int - cum_int[k - 1]) / dt;
            cum_int[k] = target_int;
        } else {
            // Semi-annual fixed leg (6M steps)
            const n_coupons: usize = @intCast(@divTrunc(inst.months, 6));
            var pay_times = try alloc.alloc(f64, n_coupons);
            var dcfs = try alloc.alloc(f64, n_coupons);
            defer alloc.free(pay_times);
            defer alloc.free(dcfs);

            var prev_d = base_date;
            var j: usize = 0;
            while (j < n_coupons) : (j += 1) {
                const m_off: i32 = @intCast((j + 1) * 6);
                const pd = dc.addMonths(base_date, m_off).adjustModifiedFollowing();
                pay_times[j] = dc.act365f(base_date, pd);
                dcfs[j] = dc.act360(prev_d, pd); // ISDA 30/360 or ACT/360 fixed leg
                prev_d = pd;
            }

            const ctx = SwapBootCtx{
                .times = times,
                .fwds = fwds,
                .cum_int = cum_int,
                .k_idx = k,
                .swap_pay_times = pay_times,
                .swap_dcfs = dcfs,
                .par_rate = inst.rate,
            };
            const f_sol = brentSolve(SwapBootCtx, ctx, swapObjective, -0.02, 0.25);
            fwds[k] = f_sol;
            cum_int[k] = cum_int[k - 1] + f_sol * dt;
        }
    }

    return .{
        .times = times,
        .fwds = fwds,
        .cum_int = cum_int,
    };
}
