const std = @import("std");

pub const N_TENORS: usize = 24;

pub const MarketCurves = struct {
    ttm: [N_TENORS]f64,        // years to delivery start
    f_power: [N_TENORS]f64,    // $/MWh
    f_gas: [N_TENORS]f64,      // $/MMBtu
    carbon_cost: [N_TENORS]f64,// $/MWh emission adder
    vol_power: [N_TENORS]f64,  // annualized lognormal vol
    vol_gas: [N_TENORS]f64,    // annualized lognormal vol
    rho_pg: [N_TENORS]f64,     // power-gas instantaneous correlation
    disc_r: [N_TENORS]f64,     // risk-free rate
    corr_mat: [N_TENORS][N_TENORS]f64, // cross-tenor power correlation matrix
};

pub fn buildSeasonalCurves(scenario: usize, curves: *MarketCurves) void {
    const two_pi = 2.0 * std.math.pi;
    const power_shock: f64 = switch (scenario) {
        1 => 14.5, // summer heatwave load spike
        2 => 6.0,  // winter gas squeeze pass-through
        else => 0.0,
    };
    const gas_shock: f64 = switch (scenario) {
        1 => 0.45,
        2 => 2.15, // winter gas supply tightness
        else => 0.0,
    };
    const vol_mult: f64 = switch (scenario) {
        1 => 1.18,
        2 => 1.24,
        else => 1.0,
    };

    for (0..N_TENORS) |m| {
        const mf = @as(f64, @floatFromInt(m));
        const t = (mf + 1.0) / 12.0;
        const phase = two_pi * (mf / 12.0);
        // Bimodal seasonal power shape (winter peak + summer cooling peak)
        const seasonal_p = 11.5 * @cos(2.0 * phase - 0.35) + 4.2 * @sin(phase);
        const seasonal_g = 0.85 * @cos(phase + 0.2);

        curves.ttm[m] = t;
        curves.f_power[m] = 56.0 + seasonal_p + 0.35 * mf + power_shock * @exp(-0.4 * t);
        curves.f_gas[m] = 3.85 + seasonal_g + 0.03 * mf + gas_shock * @exp(-0.55 * t);
        curves.carbon_cost[m] = 4.20 + 0.12 * mf;
        curves.vol_power[m] = (0.32 + 0.16 * @exp(-0.85 * t) + 0.04 * @sin(2.0 * phase)) * vol_mult;
        curves.vol_gas[m] = (0.26 + 0.12 * @exp(-0.70 * t) + 0.03 * @cos(phase)) * vol_mult;
        curves.rho_pg[m] = 0.68 + 0.10 * @cos(phase) - 0.03 * t;
        curves.disc_r[m] = 0.044 - 0.002 * @exp(-0.5 * t);
    }

    // Populate 24x24 cross-tenor correlation matrix with seasonal decay
    for (0..N_TENORS) |i| {
        for (0..N_TENORS) |j| {
            const dt = @abs(curves.ttm[i] - curves.ttm[j]);
            const season_i = @cos(two_pi * (@as(f64, @floatFromInt(i)) / 12.0));
            const season_j = @cos(two_pi * (@as(f64, @floatFromInt(j)) / 12.0));
            const base_c = @exp(-0.32 * dt) * (0.85 + 0.15 * season_i * season_j);
            curves.corr_mat[i][j] = if (i == j) 1.0 else @min(0.999, @max(0.05, base_c));
        }
    }
}
