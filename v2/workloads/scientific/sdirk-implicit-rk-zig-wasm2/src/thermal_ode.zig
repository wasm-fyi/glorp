const std = @import("std");

/// Stiff 2-temperature Su-Olson radiative-conductive transfer model (24 ODEs:
/// 12 spatial zones, each with material temperature T_i and radiation density E_i)
/// plus a Prothero-Robinson stiffness verification system.
pub const ZONES: usize = 12;
pub const THERMAL_DIM: usize = ZONES * 2;

pub const ThermalParams = struct {
    dt_diff: f64, // thermal conduction diffusivity
    de_diff: f64, // radiation diffusion coefficient
    opacity: f64, // stiff radiative coupling strength chi
    t_left: f64,  // hot left boundary temperature
    t_right: f64, // cold right boundary temperature
    e_left: f64,  // hot left boundary radiation density
    e_right: f64, // cold right boundary radiation density
    pulse_amp: f64,
};

pub fn initThermalState(y: []f64) void {
    for (0..ZONES) |i| {
        const x = (@as(f64, @floatFromInt(i)) + 0.5) / @as(f64, @floatFromInt(ZONES));
        const t0 = 0.25 + 0.15 * @exp(-8.0 * x * x);
        const t4 = t0 * t0 * t0 * t0;
        y[2 * i] = t0;
        y[2 * i + 1] = t4 * (1.0 + 0.2 * (1.0 - x));
    }
}

pub fn evalThermalRhs(
    t: f64,
    y: []const f64,
    dydt: []f64,
    p: ThermalParams,
) void {
    const inv_dx2: f64 = @as(f64, @floatFromInt(ZONES * ZONES));
    const pulse = p.pulse_amp * @exp(-6.0 * (t - 0.15) * (t - 0.15));

    for (0..ZONES) |i| {
        const ti = y[2 * i];
        const ei = y[2 * i + 1];

        const t_prev = if (i == 0) p.t_left else y[2 * (i - 1)];
        const t_next = if (i + 1 == ZONES) p.t_right else y[2 * (i + 1)];
        const e_prev = if (i == 0) p.e_left else y[2 * (i - 1) + 1];
        const e_next = if (i + 1 == ZONES) p.e_right else y[2 * (i + 1) + 1];

        // Nonlinear thermal conductivity & radiation coupling T^4
        const t2 = ti * ti;
        const t4 = t2 * t2;
        const chi = p.opacity * (1.0 + 0.15 * @as(f64, @floatFromInt(i % 3)));
        const coup = chi * (ei - t4);

        const src_e = if (i < 3) pulse else 0.0;
        dydt[2 * i] = p.dt_diff * inv_dx2 * (t_prev - 2.0 * ti + t_next) + coup;
        dydt[2 * i + 1] = p.de_diff * inv_dx2 * (e_prev - 2.0 * ei + e_next) - coup + src_e;
    }
}

pub fn evalThermalJacobian(
    _: f64,
    y: []const f64,
    jac: []f64,
    dim: usize,
    p: ThermalParams,
) void {
    @memset(jac[0 .. dim * dim], 0.0);
    const inv_dx2: f64 = @as(f64, @floatFromInt(ZONES * ZONES));
    const c_t = p.dt_diff * inv_dx2;
    const c_e = p.de_diff * inv_dx2;

    for (0..ZONES) |i| {
        const ti = y[2 * i];
        const t3 = ti * ti * ti;
        const chi = p.opacity * (1.0 + 0.15 * @as(f64, @floatFromInt(i % 3)));
        const d_coup_dt = -4.0 * chi * t3;
        const d_coup_de = chi;

        const row_t = 2 * i;
        const row_e = 2 * i + 1;

        jac[row_t * dim + row_t] = -2.0 * c_t + d_coup_dt;
        jac[row_t * dim + row_e] = d_coup_de;
        jac[row_e * dim + row_t] = -d_coup_dt;
        jac[row_e * dim + row_e] = -2.0 * c_e - d_coup_de;

        if (i > 0) {
            jac[row_t * dim + 2 * (i - 1)] = c_t;
            jac[row_e * dim + 2 * (i - 1) + 1] = c_e;
        }
        if (i + 1 < ZONES) {
            jac[row_t * dim + 2 * (i + 1)] = c_t;
            jac[row_e * dim + 2 * (i + 1) + 1] = c_e;
        }
    }
}

pub fn totalThermalEnergy(y: []const f64) f64 {
    var sum: f64 = 0.0;
    for (0..ZONES) |i| {
        sum += y[2 * i] + y[2 * i + 1];
    }
    return sum / @as(f64, @floatFromInt(ZONES));
}
