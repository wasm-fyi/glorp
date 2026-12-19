const std = @import("std");

pub const N: usize = 64;
pub const CELLS: usize = N * N;

const DX: f64 = 0.05;
const INV_DX: f64 = 1.0 / DX;
const INV_DX2: f64 = 1.0 / (DX * DX);
const DT: f64 = 0.0004;
pub const STEPS: usize = 160;

// Keller-Segel biological parameters
const D_U: f64 = 0.04;
const D_V: f64 = 0.25;
const CHI: f64 = 0.22;
const GROWTH_R: f64 = 0.35;
const CARRYING_K: f64 = 8.0;
const PROD_ALPHA: f64 = 0.85;
const DECAY_BETA: f64 = 0.40;

pub const State = struct {
    u: [CELLS]f64,
    u_next: [CELLS]f64,
    v: [CELLS]f64,
    v_next: [CELLS]f64,
    fx: [CELLS]f64,
    fy: [CELLS]f64,
};

pub var sim: State = undefined;

inline fn idx(x: usize, y: usize) usize {
    return y * N + x;
}

pub fn init(s: *State) void {
    var y: usize = 0;
    while (y < N) : (y += 1) {
        const fy = @as(f64, @floatFromInt(y)) * DX;
        var x: usize = 0;
        while (x < N) : (x += 1) {
            const fx = @as(f64, @floatFromInt(x)) * DX;
            const i = idx(x, y);

            // Multi-colony Gaussian initial density + harmonic perturbation
            const dx1 = fx - 1.05;
            const dy1 = fy - 1.15;
            const dx2 = fx - 2.15;
            const dy2 = fy - 2.05;
            const dx3 = fx - 1.60;
            const dy3 = fy - 0.85;

            const g1 = @exp(-(dx1 * dx1 + dy1 * dy1) * 4.5);
            const g2 = @exp(-(dx2 * dx2 + dy2 * dy2) * 5.0);
            const g3 = @exp(-(dx3 * dx3 + dy3 * dy3) * 6.0);
            const ripple = 0.08 * (1.0 + @sin(fx * 3.5) * @cos(fy * 4.0));

            s.u[i] = 0.4 + 1.8 * g1 + 1.5 * g2 + 1.2 * g3 + ripple;
            s.v[i] = 0.15 + 0.5 * (g1 + g2 + g3);
            s.u_next[i] = 0.0;
            s.v_next[i] = 0.0;
            s.fx[i] = 0.0;
            s.fy[i] = 0.0;
        }
    }
}

pub fn step(s: *State) void {
    // 1. Compute positivity-preserving upwind chemotactic fluxes on staggered faces
    var y: usize = 0;
    while (y < N) : (y += 1) {
        var x: usize = 0;
        while (x < N) : (x += 1) {
            const i = idx(x, y);
            if (x + 1 < N) {
                const dvdx = (s.v[i + 1] - s.v[i]) * INV_DX;
                const vel_x = CHI * dvdx;
                s.fx[i] = if (vel_x >= 0.0) vel_x * s.u[i] else vel_x * s.u[i + 1];
            } else {
                s.fx[i] = 0.0;
            }

            if (y + 1 < N) {
                const dvdy = (s.v[idx(x, y + 1)] - s.v[i]) * INV_DX;
                const vel_y = CHI * dvdy;
                s.fy[i] = if (vel_y >= 0.0) vel_y * s.u[i] else vel_y * s.u[idx(x, y + 1)];
            } else {
                s.fy[i] = 0.0;
            }
        }
    }

    // 2. Advance u (cell density) and v (chemoattractant) with zero-flux Neumann BCs
    y = 0;
    while (y < N) : (y += 1) {
        const ym = if (y > 0) y - 1 else 0;
        const yp = if (y + 1 < N) y + 1 else N - 1;
        var x: usize = 0;
        while (x < N) : (x += 1) {
            const xm = if (x > 0) x - 1 else 0;
            const xp = if (x + 1 < N) x + 1 else N - 1;
            const i = idx(x, y);

            const uc = s.u[i];
            const vc = s.v[i];

            const lap_u = (s.u[idx(xm, y)] + s.u[idx(xp, y)] + s.u[idx(x, ym)] + s.u[idx(x, yp)] - 4.0 * uc) * INV_DX2;
            const lap_v = (s.v[idx(xm, y)] + s.v[idx(xp, y)] + s.v[idx(x, ym)] + s.v[idx(x, yp)] - 4.0 * vc) * INV_DX2;

            const fx_left = if (x > 0) s.fx[i - 1] else 0.0;
            const fx_right = s.fx[i];
            const fy_bot = if (y > 0) s.fy[idx(x, y - 1)] else 0.0;
            const fy_top = s.fy[i];
            const div_chemo = ((fx_right - fx_left) + (fy_top - fy_bot)) * INV_DX;

            const growth = GROWTH_R * uc * (1.0 - uc / CARRYING_K);
            const du = D_U * lap_u - div_chemo + growth;
            const dv = D_V * lap_v + PROD_ALPHA * uc - DECAY_BETA * vc;

            var un = uc + DT * du;
            var vn = vc + DT * dv;
            if (un < 0.0) un = 0.0;
            if (vn < 0.0) vn = 0.0;

            s.u_next[i] = un;
            s.v_next[i] = vn;
        }
    }

    @memcpy(&s.u, &s.u_next);
    @memcpy(&s.v, &s.v_next);
}

pub fn hashState(s: *const State) u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var min_u: f64 = 1e9;
    var max_u: f64 = -1e9;
    for (0..CELLS) |i| {
        const u = s.u[i];
        const v = s.v[i];
        if (u < min_u) min_u = u;
        if (u > max_u) max_u = u;
        var buf: [16]u8 = undefined;
        std.mem.writeInt(u64, buf[0..8], @as(u64, @bitCast(u)), .little);
        std.mem.writeInt(u64, buf[8..16], @as(u64, @bitCast(v)), .little);
        hasher.update(&buf);
    }
    if (min_u < 0.0 or max_u <= min_u or std.math.isNan(max_u)) return 0;
    return hasher.final();
}
