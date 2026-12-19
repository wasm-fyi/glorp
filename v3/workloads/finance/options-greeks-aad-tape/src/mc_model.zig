const std = @import("std");
const tape_mod = @import("tape.zig");

const WengertTape = tape_mod.WengertTape;
const ADVar = tape_mod.ADVar;
const NUM_PARAMS = tape_mod.NUM_PARAMS;

pub const NUM_ASSETS: usize = 16;
pub const NUM_STEPS: usize = 8;

pub const F32x4 = @Vector(4, f32);
pub const F64x2 = @Vector(2, f64);

pub const ModelParams = struct {
    spots: [NUM_ASSETS]f64, // 0..15 (16 Deltas)
    vols: [NUM_ASSETS]f64, // 16..31 (16 Vegas)
    skews: [NUM_ASSETS]f64, // 32..47 (16 Skew-Vegas)
    corr_loadings: [4]f64, // 48..51 (4 Factor Correlation Greeks)
    rate: f64, // 52 (Rho)
    div_yield: f64, // 53 (Div-Rho)
    kappa: f64, // 54 (Mean reversion speed)
    vol_of_vol: f64, // 55 (Vol-of-vol)
};

pub fn defaultModelParams() ModelParams {
    var p: ModelParams = undefined;
    for (0..NUM_ASSETS) |i| {
        const fi: f64 = @floatFromInt(i);
        p.spots[i] = 95.0 + fi * 2.5;
        p.vols[i] = 0.18 + @as(f64, @floatFromInt(i % 5)) * 0.025;
        p.skews[i] = -0.14 - @as(f64, @floatFromInt(i % 4)) * 0.03;
    }
    p.corr_loadings = .{ 0.62, 0.54, 0.48, 0.41 };
    p.rate = 0.0425;
    p.div_yield = 0.0165;
    p.kappa = 1.85;
    p.vol_of_vol = 0.32;
    return p;
}

pub const ParamVars = struct {
    spots: [NUM_ASSETS]ADVar,
    vols: [NUM_ASSETS]ADVar,
    skews: [NUM_ASSETS]ADVar,
    corr: [4]ADVar,
    rate: ADVar,
    div_yield: ADVar,
    kappa: ADVar,
    vol_of_vol: ADVar,
};

pub fn loadParamsOnTape(t: *WengertTape, p: *const ModelParams) ParamVars {
    var pv: ParamVars = undefined;
    for (0..NUM_ASSETS) |i| {
        pv.spots[i] = t.pushLeaf(p.spots[i]);
    }
    for (0..NUM_ASSETS) |i| {
        pv.vols[i] = t.pushLeaf(p.vols[i]);
    }
    for (0..NUM_ASSETS) |i| {
        pv.skews[i] = t.pushLeaf(p.skews[i]);
    }
    for (0..4) |k| {
        pv.corr[k] = t.pushLeaf(p.corr_loadings[k]);
    }
    pv.rate = t.pushLeaf(p.rate);
    pv.div_yield = t.pushLeaf(p.div_yield);
    pv.kappa = t.pushLeaf(p.kappa);
    pv.vol_of_vol = t.pushLeaf(p.vol_of_vol);
    return pv;
}

/// Relaxed-SIMD vectorized normal variate rotation & drift precomputation across 4 assets/factors.
pub inline fn simdCombineNormals(
    z_indep: *const [NUM_ASSETS]f32,
    z_factors: [4]f32,
    loadings: [4]f32,
    out_corr: *[NUM_ASSETS]f64,
) void {
    const v_fac = F32x4{ z_factors[0], z_factors[1], z_factors[2], z_factors[3] };
    const v_rho = F32x4{ loadings[0], loadings[1], loadings[2], loadings[3] };
    const v_one: F32x4 = @splat(1.0);
    // Compute sqrt(1 - rho^2) via relaxed_madd: (-rho * rho + 1)
    const v_one_minus_r2 = @mulAdd(F32x4, -v_rho, v_rho, v_one);
    const v_idio_scale = @sqrt(@max(v_one_minus_r2, @as(F32x4, @splat(0.01))));

    var blk: usize = 0;
    while (blk < NUM_ASSETS) : (blk += 4) {
        const v_z = F32x4{ z_indep[blk], z_indep[blk + 1], z_indep[blk + 2], z_indep[blk + 3] };
        const v_common = v_rho * v_fac;
        // Relaxed FMA: z_corr = v_z * idio_scale + common_factor
        const v_comb = @mulAdd(F32x4, v_z, v_idio_scale, v_common);
        out_corr[blk] = @floatCast(v_comb[0]);
        out_corr[blk + 1] = @floatCast(v_comb[1]);
        out_corr[blk + 2] = @floatCast(v_comb[2]);
        out_corr[blk + 3] = @floatCast(v_comb[3]);
    }
}

/// Evaluates one simulated multi-asset path batch on the Wengert tape and returns the discounted payoff ADVar.
pub fn simulatePathOnTape(
    t: *WengertTape,
    pv: *const ParamVars,
    z_steps: *const [NUM_STEPS][NUM_ASSETS]f64,
    z_vol_steps: *const [NUM_STEPS]f64,
    maturity: f64,
    strike: f64,
) ADVar {
    const dt = maturity / @as(f64, @floatFromInt(NUM_STEPS));
    const sqrt_dt = @sqrt(dt);

    var spots_cur: [NUM_ASSETS]ADVar = pv.spots;
    var vol_state = t.pushLeaf(1.0);
    var basket_avg_acc = t.pushLeaf(0.0);

    const net_carry = t.sub(pv.rate, pv.div_yield);

    for (0..NUM_STEPS) |step| {
        // CIR-like stochastic variance multiplier: v_{t+1} = v_t + kappa*(1 - v_t)*dt + vol_of_vol*sqrt(v_t)*dW
        const one_v = t.pushLeaf(1.0);
        const diff_v = t.sub(one_v, vol_state);
        const drift_v = t.scale(t.mul(pv.kappa, diff_v), dt);
        const sqrt_v = t.sqrt(vol_state);
        const diff_shock = t.scale(t.mul(pv.vol_of_vol, sqrt_v), sqrt_dt * z_vol_steps[step]);
        const next_v_raw = t.add(vol_state, t.add(drift_v, diff_shock));
        vol_state = t.addConst(t.smoothMaxZero(t.addConst(next_v_raw, -0.15), 0.05), 0.15);

        const vol_mult = t.sqrt(vol_state);
        var step_basket = t.pushLeaf(0.0);

        for (0..NUM_ASSETS) |a| {
            // Local-vol skew adjustment around initial spot: sigma_eff = sigma_a * (1 + skew_a * log(S_t / S_0)) * vol_mult
            const moneyness = t.log(t.div(spots_cur[a], pv.spots[a]));
            const skew_adj = t.addConst(t.mul(pv.skews[a], moneyness), 1.0);
            const eff_vol = t.mul(t.mul(pv.vols[a], skew_adj), vol_mult);
            const eff_var = t.mul(eff_vol, eff_vol);

            // Log-Euler step with correlation loading sensitivity
            const corr_grp = a & 3;
            const rho_a = pv.corr[corr_grp];
            const one_c = t.pushLeaf(1.0);
            const idio_factor = t.sqrt(t.sub(one_c, t.mul(rho_a, rho_a)));
            const z_eff = t.add(
                t.scale(rho_a, z_vol_steps[step]),
                t.scale(idio_factor, z_steps[step][a]),
            );

            const half_var = t.scale(eff_var, 0.5);
            const drift = t.scale(t.sub(net_carry, half_var), dt);
            const diff = t.scale(t.mul(eff_vol, z_eff), sqrt_dt);
            const log_ret = t.add(drift, diff);
            spots_cur[a] = t.mul(spots_cur[a], t.exp(log_ret));

            // Relative performance S_T / S_0
            const rel = t.div(spots_cur[a], pv.spots[a]);
            step_basket = t.add(step_basket, rel);
        }

        const step_avg = t.scale(step_basket, 1.0 / @as(f64, @floatFromInt(NUM_ASSETS)));
        basket_avg_acc = t.add(basket_avg_acc, step_avg);
    }

    // Asian-Basket Call + Smooth Down-and-In Digital Put Cushion payoff
    const asian_perf = t.scale(basket_avg_acc, 1.0 / @as(f64, @floatFromInt(NUM_STEPS)));
    const notional_perf = t.scale(asian_perf, 100.0);
    const call_spread = t.addConst(notional_perf, -strike);
    const call_payoff = t.smoothMaxZero(call_spread, 0.75);

    const barrier_breach = t.smoothDigital(t.addConst(t.scale(notional_perf, -1.0), 88.0), 1.5);
    const digital_coupon = t.scale(barrier_breach, 4.5);

    const total_payoff = t.add(call_payoff, digital_coupon);
    const disc = t.exp(t.scale(pv.rate, -maturity));
    return t.mul(total_payoff, disc);
}

comptime {
    if (NUM_PARAMS != 56) {
        @compileError("Expected 56 parameters");
    }
}
