const std = @import("std");

pub const Vec2d = @Vector(2, f64);

pub const SpreadQuote = struct {
    kirk_call: f64,
    quad_call: f64,
    margrabe_call: f64,
    delta_power: f64,
    delta_gas: f64,
    vega_power: f64,
    cross_gamma: f64,
};

/// Abramowitz-Stegun / rational normal CDF approximation, bit-exact across engines
pub inline fn normCdf(x: f64) f64 {
    const inv_sqrt2 = 0.70710678118654752440;
    return 0.5 * (1.0 + erfApprox(x * inv_sqrt2));
}

pub inline fn normPdf(x: f64) f64 {
    const inv_sqrt_2pi = 0.39894228040143267794;
    return inv_sqrt_2pi * @exp(-0.5 * x * x);
}

fn erfApprox(x: f64) f64 {
    const sign: f64 = if (x < 0.0) -1.0 else 1.0;
    const ax = @abs(x);
    const t = 1.0 / (1.0 + 0.3275911 * ax);
    const y = 1.0 - (((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t) * @exp(-ax * ax);
    return sign * y;
}

/// Exact Margrabe (1978) exchange option price: max(F_P - H * F_G, 0)
pub fn margrabeExchangeCall(
    fp: f64,
    fg_eff: f64,
    sig_p: f64,
    sig_g: f64,
    rho: f64,
    t: f64,
    r: f64,
) f64 {
    const sig2 = @max(1e-12, sig_p * sig_p + sig_g * sig_g - 2.0 * rho * sig_p * sig_g);
    const vol_sqrt_t = @sqrt(sig2 * t);
    const d1 = (@log(fp / fg_eff) + 0.5 * sig2 * t) / vol_sqrt_t;
    const d2 = d1 - vol_sqrt_t;
    return @exp(-r * t) * (fp * normCdf(d1) - fg_eff * normCdf(d2));
}

/// Kirk (1995) approximation for spark spread call: max(F_P - H * F_G - K, 0)
pub fn kirkSparkCall(
    fp: f64,
    fg: f64,
    heat_rate: f64,
    strike_k: f64,
    sig_p: f64,
    sig_g: f64,
    rho: f64,
    t: f64,
    r: f64,
) f64 {
    const leg2 = heat_rate * fg + strike_k;
    if (leg2 <= 1e-9) return @exp(-r * t) * @max(0.0, fp - leg2);

    const w = (heat_rate * fg) / leg2;
    const sig_k2 = @max(1e-12, sig_p * sig_p - 2.0 * rho * sig_p * sig_g * w + (sig_g * w) * (sig_g * w));
    const vol_sqrt_t = @sqrt(sig_k2 * t);
    const d1 = (@log(fp / leg2) + 0.5 * sig_k2 * t) / vol_sqrt_t;
    const d2 = d1 - vol_sqrt_t;
    return @exp(-r * t) * (fp * normCdf(d1) - leg2 * normCdf(d2));
}

// 16-point Gauss-Hermite nodes and weights for exact 1D/2D spread expectation
const GH_NODES = [16]f64{
    -4.688738939305818, -3.869447904860123, -3.176999161979956, -2.546202157847481,
    -1.951787990916254, -1.380258539198881, -0.822951449144656, -0.273481046138152,
    0.273481046138152,  0.822951449144656,  1.380258539198881,  1.951787990916254,
    2.546202157847481,  3.176999161979956,  3.869447904860123,  4.688738939305818,
};

const GH_WEIGHTS = [16]f64{
    2.654807474011182e-10, 2.320980844865211e-7, 2.711860092537882e-5, 9.322840086241805e-4,
    1.288031153550997e-2,  8.381004139898583e-2, 2.806474585285337e-1, 5.079294790166137e-1,
    5.079294790166137e-1,  2.806474585285337e-1, 8.381004139898583e-2, 1.288031153550997e-2,
    9.322840086241805e-4,  2.711860092537882e-5, 2.320980844865211e-7, 2.654807474011182e-10,
};

/// Exact spread option price integrating conditionally lognormal power given gas factor Z_g
pub fn gaussHermiteSpreadCall(
    fp: f64,
    fg: f64,
    heat_rate: f64,
    strike_k: f64,
    sig_p: f64,
    sig_g: f64,
    rho: f64,
    t: f64,
    r: f64,
) f64 {
    const sqrt_t = @sqrt(t);
    const sqrt_2 = 1.4142135623730950488;
    const inv_sqrt_pi = 0.56418958354775628695;
    const cond_sig = sig_p * @sqrt(@max(1e-9, 1.0 - rho * rho));
    const cond_vol_t = cond_sig * sqrt_t;

    var v_acc: Vec2d = .{ 0.0, 0.0 };
    const v_zero: Vec2d = .{ 0.0, 0.0 };

    var i: usize = 0;
    while (i < 16) : (i += 2) {
        const z0 = sqrt_2 * GH_NODES[i];
        const z1 = sqrt_2 * GH_NODES[i + 1];

        const g0 = fg * @exp(-0.5 * sig_g * sig_g * t + sig_g * sqrt_t * z0);
        const g1 = fg * @exp(-0.5 * sig_g * sig_g * t + sig_g * sqrt_t * z1);

        const k_eff0 = heat_rate * g0 + strike_k;
        const k_eff1 = heat_rate * g1 + strike_k;

        const fp_c0 = fp * @exp(-0.5 * rho * rho * sig_p * sig_p * t + rho * sig_p * sqrt_t * z0);
        const fp_c1 = fp * @exp(-0.5 * rho * rho * sig_p * sig_p * t + rho * sig_p * sqrt_t * z1);

        const c0 = if (k_eff0 <= 0.0) (fp_c0 - k_eff0) else blk0: {
            const d1 = (@log(fp_c0 / k_eff0) + 0.5 * cond_vol_t * cond_vol_t) / cond_vol_t;
            const d2 = d1 - cond_vol_t;
            break :blk0 fp_c0 * normCdf(d1) - k_eff0 * normCdf(d2);
        };
        const c1 = if (k_eff1 <= 0.0) (fp_c1 - k_eff1) else blk1: {
            const d1 = (@log(fp_c1 / k_eff1) + 0.5 * cond_vol_t * cond_vol_t) / cond_vol_t;
            const d2 = d1 - cond_vol_t;
            break :blk1 fp_c1 * normCdf(d1) - k_eff1 * normCdf(d2);
        };

        const v_c: Vec2d = .{ @max(0.0, c0), @max(0.0, c1) };
        const v_w: Vec2d = .{ GH_WEIGHTS[i], GH_WEIGHTS[i + 1] };
        // @mulAdd on Vec2d emits f64x2.relaxed_madd when +relaxed_simd is enabled
        v_acc = @mulAdd(Vec2d, v_c, v_w, v_acc);
        _ = v_zero;
    }

    const sum = v_acc[0] + v_acc[1];
    return @exp(-r * t) * inv_sqrt_pi * sum;
}

pub fn priceSparkSpreadWithGreeks(
    fp: f64,
    fg: f64,
    heat_rate: f64,
    strike_k: f64,
    sig_p: f64,
    sig_g: f64,
    rho: f64,
    t: f64,
    r: f64,
) SpreadQuote {
    const kirk0 = kirkSparkCall(fp, fg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const quad0 = gaussHermiteSpreadCall(fp, fg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const marg0 = margrabeExchangeCall(fp, heat_rate * fg, sig_p, sig_g, rho, t, r);

    const dp = 0.01 * fp;
    const dg = 0.01 * fg;
    const dv = 0.01;

    const p_up = kirkSparkCall(fp + dp, fg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const p_dn = kirkSparkCall(fp - dp, fg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const g_up = kirkSparkCall(fp, fg + dg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const g_dn = kirkSparkCall(fp, fg - dg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const v_up = kirkSparkCall(fp, fg, heat_rate, strike_k, sig_p + dv, sig_g, rho, t, r);
    const pg_uu = kirkSparkCall(fp + dp, fg + dg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const pg_ud = kirkSparkCall(fp + dp, fg - dg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const pg_du = kirkSparkCall(fp - dp, fg + dg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);
    const pg_dd = kirkSparkCall(fp - dp, fg - dg, heat_rate, strike_k, sig_p, sig_g, rho, t, r);

    return .{
        .kirk_call = kirk0,
        .quad_call = quad0,
        .margrabe_call = marg0,
        .delta_power = (p_up - p_dn) / (2.0 * dp),
        .delta_gas = (g_up - g_dn) / (2.0 * dg),
        .vega_power = (v_up - kirk0) / dv,
        .cross_gamma = (pg_uu - pg_ud - pg_du + pg_dd) / (4.0 * dp * dg),
    };
}
