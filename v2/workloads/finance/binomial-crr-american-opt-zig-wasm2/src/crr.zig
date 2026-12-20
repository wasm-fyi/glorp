const std = @import("std");

pub const OptionKind = enum {
    call,
    put,
};

pub const ExerciseStyle = enum {
    european,
    american,
    bermudan,
};

pub const Dividend = struct {
    time: f64,
    amount: f64,
    is_proportional: bool,
};

pub const ContractSpec = struct {
    spot: f64,
    strike: f64,
    rate: f64,
    div_yield: f64,
    vol: f64,
    maturity: f64,
    steps: usize,
    kind: OptionKind,
    style: ExerciseStyle,
    bermudan_stride: usize,
    dividends: []const Dividend,
};

pub const PriceResult = struct {
    price: f64,
    delta: f64,
    gamma: f64,
    theta: f64,
    early_exercise_nodes: u32,
};

inline fn intrinsic(spot: f64, strike: f64, kind: OptionKind) f64 {
    return switch (kind) {
        .call => @max(spot - strike, 0.0),
        .put => @max(strike - spot, 0.0),
    };
}

pub fn priceCrr(allocator: std.mem.Allocator, spec: ContractSpec) !PriceResult {
    const n = spec.steps;
    const dt = spec.maturity / @as(f64, @floatFromInt(n));
    const u = @exp(spec.vol * @sqrt(dt));
    const d = 1.0 / u;
    const growth = @exp((spec.rate - spec.div_yield) * dt);
    const p = std.math.clamp((growth - d) / (u - d), 0.0, 1.0);
    const q = 1.0 - p;
    const disc = @exp(-spec.rate * dt);

    // Precompute proportional dividend multiplier remaining after each step
    // and PV of remaining cash dividends at each time step (escrowed model).
    const values = try allocator.alloc(f64, n + 1);
    defer allocator.free(values);

    const cash_pv = try allocator.alloc(f64, n + 1);
    defer allocator.free(cash_pv);

    const prop_factor = try allocator.alloc(f64, n + 1);
    defer allocator.free(prop_factor);

    for (0..n + 1) |step| {
        const t = @as(f64, @floatFromInt(step)) * dt;
        var pv: f64 = 0.0;
        var pf: f64 = 1.0;
        for (spec.dividends) |div| {
            if (div.time > t + 1e-12 and div.time <= spec.maturity + 1e-12) {
                if (div.is_proportional) {
                    pf *= (1.0 - div.amount);
                } else {
                    pv += div.amount * @exp(-spec.rate * (div.time - t));
                }
            }
        }
        cash_pv[step] = pv;
        prop_factor[step] = pf;
    }

    // Escrowed initial spot = S_0 - PV(all cash dividends in (0, T])
    const s0_adj = @max(spec.spot - cash_pv[0], 1e-6) * prop_factor[0];

    // Terminal payoff at step n
    var u_pow: f64 = std.math.pow(f64, d, @as(f64, @floatFromInt(n)));
    const u_over_d = u * u;
    for (0..n + 1) |j| {
        const s_node = s0_adj * u_pow;
        values[j] = intrinsic(s_node, spec.strike, spec.kind);
        u_pow *= u_over_d;
    }

    var early_nodes: u32 = 0;
    var v10: f64 = 0.0;
    var v11: f64 = 0.0;
    var v20: f64 = 0.0;
    var v21: f64 = 0.0;
    var v22: f64 = 0.0;

    // 1D backward induction from step n - 1 down to 0
    var step: usize = n;
    while (step > 0) {
        step -= 1;
        const can_exercise = switch (spec.style) {
            .european => false,
            .american => true,
            .bermudan => (step > 0 and (step % spec.bermudan_stride) == 0),
        };

        var s_base = @max(spec.spot - cash_pv[0], 1e-6) *
            std.math.pow(f64, d, @as(f64, @floatFromInt(step)));
        const ex_mult = prop_factor[step];
        const pv_rem = cash_pv[step];

        for (0..step + 1) |j| {
            const hold = disc * (p * values[j + 1] + q * values[j]);
            if (can_exercise) {
                const s_spot = s_base * ex_mult + pv_rem;
                const ex_val = intrinsic(s_spot, spec.strike, spec.kind);
                if (ex_val > hold + 1e-12) {
                    values[j] = ex_val;
                    early_nodes += 1;
                } else {
                    values[j] = hold;
                }
            } else {
                values[j] = hold;
            }
            s_base *= u_over_d;
        }

        if (step == 2) {
            v20 = values[0];
            v21 = values[1];
            v22 = values[2];
        } else if (step == 1) {
            v10 = values[0];
            v11 = values[1];
        }
    }

    const s_u = spec.spot * u;
    const s_d = spec.spot * d;
    const delta = (v11 - v10) / (s_u - s_d);

    const s_uu = spec.spot * u * u;
    const s_dd = spec.spot * d * d;
    const h_mid = 0.5 * (s_uu - s_dd);
    const d_up = (v22 - v21) / (s_uu - spec.spot);
    const d_dn = (v21 - v20) / (spec.spot - s_dd);
    const gamma = (d_up - d_dn) / h_mid;
    const theta = (v21 - values[0]) / (2.0 * dt);

    return PriceResult{
        .price = values[0],
        .delta = delta,
        .gamma = gamma,
        .theta = theta,
        .early_exercise_nodes = early_nodes,
    };
}
