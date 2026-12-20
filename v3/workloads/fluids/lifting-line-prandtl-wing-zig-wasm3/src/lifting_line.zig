const std = @import("std");
const airfoil = @import("airfoil.zig");

pub const N_STATIONS: usize = 64;
const MAX_ITERS: usize = 90;
const PI: f64 = 3.14159265358979323846;
const DEG_TO_RAD: f64 = PI / 180.0;

// Wing geometry (tapered, twisted finite wing)
const WING_SPAN: f64 = 12.0; // b (m)
const SEMI_SPAN: f64 = WING_SPAN * 0.5;
const ROOT_CHORD: f64 = 1.60;
const TIP_CHORD: f64 = 0.72;
const WASHOUT_DEG: f64 = -3.5; // tip nose-down geometric twist
const V_INF: f64 = 50.0; // m/s

pub const WingSolver = struct {
    theta: [N_STATIONS]f64,
    sin_theta: [N_STATIONS]f64,
    y: [N_STATIONS]f64,
    chord: [N_STATIONS]f64,
    twist_rad: [N_STATIONS]f64,
    gamma: [N_STATIONS]f64,
    a_fourier: [N_STATIONS]f64,
    sin_table: [N_STATIONS * N_STATIONS]f64, // sin((n+1) * theta_i)
    wing_area: f64,
    aspect_ratio: f64,
};

pub var solver: WingSolver = undefined;

pub fn initWing(w: *WingSolver) void {
    var area_sum: f64 = 0.0;
    const dtheta = PI / @as(f64, @floatFromInt(N_STATIONS + 1));

    var i: usize = 0;
    while (i < N_STATIONS) : (i += 1) {
        const th = @as(f64, @floatFromInt(i + 1)) * dtheta;
        const sth = @sin(th);
        const cth = @cos(th);
        const yi = -SEMI_SPAN * cth;
        const eta = @abs(cth); // normalized span |y| / (b/2) in [0, 1]

        // Tapered chord with smooth elliptical tip rounding
        const ci = ROOT_CHORD + (TIP_CHORD - ROOT_CHORD) * eta;
        const twist = WASHOUT_DEG * eta * DEG_TO_RAD;

        w.theta[i] = th;
        w.sin_theta[i] = sth;
        w.y[i] = yi;
        w.chord[i] = ci;
        w.twist_rad[i] = twist;
        w.gamma[i] = 0.0;

        // Trapezoidal span integration in theta: dy = (b/2)*sin(theta)*dtheta
        area_sum += ci * SEMI_SPAN * sth * dtheta;

        var n: usize = 0;
        while (n < N_STATIONS) : (n += 1) {
            const mode = @as(f64, @floatFromInt(n + 1));
            w.sin_table[i * N_STATIONS + n] = @sin(mode * th);
        }
    }

    w.wing_area = area_sum;
    w.aspect_ratio = (WING_SPAN * WING_SPAN) / area_sum;
}

pub const PolarPoint = struct {
    cl: f64,
    cdi: f64,
    cdp: f64,
    oswald_e: f64,
    root_bending: f64,
    stalled_stations: u32,
};

pub fn solveAngleOfAttack(w: *WingSolver, alpha_root_deg: f64) PolarPoint {
    const alpha_root = alpha_root_deg * DEG_TO_RAD;
    const dtheta = PI / @as(f64, @floatFromInt(N_STATIONS + 1));
    const dst_scale = 2.0 / @as(f64, @floatFromInt(N_STATIONS + 1));
    const norm_div = 1.0 / (2.0 * WING_SPAN * V_INF);

    // Seed initial elliptical circulation from root angle
    const seed_polar = airfoil.samplePolar(alpha_root);
    var i: usize = 0;
    while (i < N_STATIONS) : (i += 1) {
        w.gamma[i] = 0.5 * V_INF * w.chord[i] * seed_polar.cl * w.sin_theta[i];
    }

    // Damped nonlinear Gauss-Jacobi relaxation coupling Fourier vortex sheet & airfoil LUT
    const relax: f64 = 0.09;
    var iter: usize = 0;
    while (iter < MAX_ITERS) : (iter += 1) {
        // 1. Discrete sine transform: Gamma(theta) -> Fourier coefficients A_n
        var n: usize = 0;
        while (n < N_STATIONS) : (n += 1) {
            var sum_mode: f64 = 0.0;
            i = 0;
            while (i < N_STATIONS) : (i += 1) {
                sum_mode += (w.gamma[i] * norm_div) * w.sin_table[i * N_STATIONS + n];
            }
            w.a_fourier[n] = dst_scale * sum_mode;
        }

        // 2. Evaluate induced angle of attack, sample nonlinear airfoil LUT, relax Gamma
        var max_delta: f64 = 0.0;
        i = 0;
        while (i < N_STATIONS) : (i += 1) {
            var alpha_i_sum: f64 = 0.0;
            n = 0;
            while (n < N_STATIONS) : (n += 1) {
                const mode = @as(f64, @floatFromInt(n + 1));
                alpha_i_sum += mode * w.a_fourier[n] * w.sin_table[i * N_STATIONS + n];
            }
            const alpha_ind = alpha_i_sum / w.sin_theta[i];
            const alpha_eff = alpha_root + w.twist_rad[i] - alpha_ind;
            const sec = airfoil.samplePolar(alpha_eff);

            const gamma_new = 0.5 * V_INF * w.chord[i] * sec.cl;
            const diff = gamma_new - w.gamma[i];
            w.gamma[i] += relax * diff;
            const ad = @abs(diff);
            if (ad > max_delta) max_delta = ad;
        }

        if (max_delta < 1.0e-5) break;
    }

    // Final Fourier recomputation and spanwise aerodynamic integration
    var n: usize = 0;
    while (n < N_STATIONS) : (n += 1) {
        var sum_mode: f64 = 0.0;
        i = 0;
        while (i < N_STATIONS) : (i += 1) {
            sum_mode += (w.gamma[i] * norm_div) * w.sin_table[i * N_STATIONS + n];
        }
        w.a_fourier[n] = dst_scale * sum_mode;
    }

    var lift_integral: f64 = 0.0;
    var cdp_integral: f64 = 0.0;
    var root_bend: f64 = 0.0;
    var stalled: u32 = 0;

    i = 0;
    while (i < N_STATIONS) : (i += 1) {
        var alpha_i_sum: f64 = 0.0;
        n = 0;
        while (n < N_STATIONS) : (n += 1) {
            const mode = @as(f64, @floatFromInt(n + 1));
            alpha_i_sum += mode * w.a_fourier[n] * w.sin_table[i * N_STATIONS + n];
        }
        const alpha_ind = alpha_i_sum / w.sin_theta[i];
        const alpha_eff = alpha_root + w.twist_rad[i] - alpha_ind;
        const sec = airfoil.samplePolar(alpha_eff);
        if (alpha_eff > 14.5 * DEG_TO_RAD) stalled += 1;

        const dy = SEMI_SPAN * w.sin_theta[i] * dtheta;
        const local_lift = w.gamma[i] * dy;
        lift_integral += local_lift;
        cdp_integral += w.chord[i] * sec.cd * dy;
        root_bend += local_lift * @abs(w.y[i]);
    }

    const cl = (2.0 * lift_integral) / (V_INF * w.wing_area);
    const cdp = cdp_integral / w.wing_area;

    var cdi_sum: f64 = 0.0;
    n = 0;
    while (n < N_STATIONS) : (n += 1) {
        const mode = @as(f64, @floatFromInt(n + 1));
        const an = w.a_fourier[n];
        cdi_sum += mode * an * an;
    }
    const cdi = PI * w.aspect_ratio * cdi_sum;
    const oswald = if (cdi > 1.0e-9) (cl * cl) / (PI * w.aspect_ratio * cdi) else 1.0;

    return .{
        .cl = cl,
        .cdi = cdi,
        .cdp = cdp,
        .oswald_e = oswald,
        .root_bending = root_bend,
        .stalled_stations = stalled,
    };
}
