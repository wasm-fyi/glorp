const std = @import("std");
const sabr = @import("sabr.zig");

fn quantize(v: f64, scale: f64) u64 {
    const s = std.math.clamp(v * scale, -9.0e17, 9.0e17);
    const q: i64 = @intFromFloat(if (s >= 0.0) s + 0.5 else s - 0.5);
    return @bitCast(q);
}

fn verifyKat() bool {
    // 1. Exact synthetic smile recovery test:
    // F = 0.038 (3.8% swap rate), T = 2.0y, beta = 0.5, true (alpha=0.042, rho=-0.32, nu=0.45)
    const f: f64 = 0.038;
    const t: f64 = 2.0;
    const beta: f64 = 0.5;
    const truth = sabr.SabrParams{ .alpha = 0.042, .beta = beta, .rho = -0.32, .nu = 0.45 };

    var pts: [11]sabr.SmilePoint = undefined;
    for (0..11) |i| {
        const offset = -0.015 + 0.003 * @as(f64, @floatFromInt(i));
        const k = f + offset;
        pts[i] = .{
            .strike = k,
            .mkt_vol = sabr.haganSabrVol(f, k, t, truth),
            .weight = 1.0,
        };
    }

    const init = sabr.SabrParams{ .alpha = 0.030, .beta = beta, .rho = 0.0, .nu = 0.25 };
    const res = sabr.calibrateSabrLM(f, t, beta, &pts, init);
    if (!res.converged or !res.butterfly_ok) return false;
    if (@abs(res.params.alpha - truth.alpha) > 1.0e-5) return false;
    if (@abs(res.params.rho - truth.rho) > 1.0e-4) return false;
    if (@abs(res.params.nu - truth.nu) > 1.0e-4) return false;
    if (res.rmse_bps > 1.0e-3) return false;

    // 2. ATM limit continuity test
    const v_atm = sabr.haganSabrVol(f, f, t, truth);
    const v_near = sabr.haganSabrVol(f, f + 1.0e-6, t, truth);
    if (@abs(v_atm - v_near) > 1.0e-4) return false;

    return true;
}

pub export fn benchmark() u64 {
    if (!verifyKat()) return 0xDEAD0001;

    var hasher = std.hash.Fnv1a_64.init();
    var prng = std.Random.DefaultPrng.init(0x5341_4252_564F_4C32);
    const rand = prng.random();

    // 24-node Swaption & FX smile surface across tenors & underlyings
    const tenors = [_]f64{ 0.25, 0.5, 1.0, 2.0, 5.0, 10.0 };
    const forwards = [_]f64{ 1.085, 151.4, 0.0345, 0.0415 }; // EURUSD, USDJPY, EUR 10y, USD 10y
    const betas = [_]f64{ 1.0, 1.0, 0.5, 0.5 };

    for (0..4) |ccy| {
        const f = forwards[ccy];
        const beta = betas[ccy];

        for (0..6) |ten_idx| {
            const t = tenors[ten_idx];
            // Market quote construction: ATM vol, 25D RR, 25D BF, 10D RR, 10D BF
            const base_atm: f64 = if (ccy < 2) 0.082 + 0.008 * @sqrt(t) else 0.24 + 0.02 * @sqrt(t);
            const rr25_base: f64 = if (ccy == 1) -0.014 else -0.008;
            const rr25: f64 = rr25_base * (1.0 + 0.1 * rand.float(f64));
            const bf25 = 0.0045 + 0.002 * rand.float(f64);
            const rr10 = 1.75 * rr25;
            const bf10 = 2.65 * bf25;

            // Convert FX/Swaption RR & BF quotes into 9 smile points (10P, 15P, 25P, 35P, ATM, 35C, 25C, 15C, 10C)
            const v_atm = base_atm;
            const v_25c = v_atm + bf25 + 0.5 * rr25;
            const v_25p = v_atm + bf25 - 0.5 * rr25;
            const v_10c = v_atm + bf10 + 0.5 * rr10;
            const v_10p = v_atm + bf10 - 0.5 * rr10;
            const v_35c = 0.55 * v_atm + 0.45 * v_25c;
            const v_35p = 0.55 * v_atm + 0.45 * v_25p;
            const v_15c = 0.45 * v_25c + 0.55 * v_10c;
            const v_15p = 0.45 * v_25p + 0.55 * v_10p;

            const s_atm: f64 = if (ccy >= 2) f * v_atm else v_atm;

            const pts = [_]sabr.SmilePoint{
                .{ .strike = sabr.deltaToStrike(f, t, v_10p, false, 0.10), .mkt_vol = v_10p, .weight = 0.75 },
                .{ .strike = sabr.deltaToStrike(f, t, v_15p, false, 0.15), .mkt_vol = v_15p, .weight = 0.85 },
                .{ .strike = sabr.deltaToStrike(f, t, v_25p, false, 0.25), .mkt_vol = v_25p, .weight = 1.0 },
                .{ .strike = sabr.deltaToStrike(f, t, v_35p, false, 0.35), .mkt_vol = v_35p, .weight = 1.0 },
                .{ .strike = f, .mkt_vol = v_atm, .weight = 1.5 },
                .{ .strike = sabr.deltaToStrike(f, t, v_35c, true, 0.35), .mkt_vol = v_35c, .weight = 1.0 },
                .{ .strike = sabr.deltaToStrike(f, t, v_25c, true, 0.25), .mkt_vol = v_25c, .weight = 1.0 },
                .{ .strike = sabr.deltaToStrike(f, t, v_15c, true, 0.15), .mkt_vol = v_15c, .weight = 0.85 },
                .{ .strike = sabr.deltaToStrike(f, t, v_10c, true, 0.10), .mkt_vol = v_10c, .weight = 0.75 },
            };

            const init_alpha = s_atm * std.math.pow(f64, f, 1.0 - beta) / f;
            const init = sabr.SabrParams{
                .alpha = init_alpha,
                .beta = beta,
                .rho = -0.15,
                .nu = 0.35,
            };

            const res = sabr.calibrateSabrLM(f, t, beta, &pts, init);
            if (!res.butterfly_ok) return 0xDEAD0002;

            const wing_lo = sabr.haganSabrVol(f, f * 0.88, t, res.params);
            const wing_hi = sabr.haganSabrVol(f, f * 1.12, t, res.params);

            const q_alpha = quantize(res.params.alpha, 1.0e6);
            const q_rho = quantize(res.params.rho, 1.0e6);
            const q_nu = quantize(res.params.nu, 1.0e6);
            const q_rmse = quantize(res.rmse_bps, 1.0e4);
            const q_wlo = quantize(wing_lo, 1.0e6);
            const q_whi = quantize(wing_hi, 1.0e6);

            hasher.update(std.mem.asBytes(&q_alpha));
            hasher.update(std.mem.asBytes(&q_rho));
            hasher.update(std.mem.asBytes(&q_nu));
            hasher.update(std.mem.asBytes(&q_rmse));
            hasher.update(std.mem.asBytes(&q_wlo));
            hasher.update(std.mem.asBytes(&q_whi));
            hasher.update(std.mem.asBytes(&res.iters));
        }
    }

    return hasher.final();
}
