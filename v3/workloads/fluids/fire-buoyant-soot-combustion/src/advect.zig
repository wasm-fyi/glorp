const std = @import("std");
const g = @import("grid.zig");

const NX = g.NX;
const NY = g.NY;
const DX = g.DX;
const INV_DX = g.INV_DX;
const FireGrid = g.FireGrid;
const SimParams = g.SimParams;

/// Convert between fuel-side and product-side velocities at a point using
/// Nguyen-Fedkiw expansion jump: u_product - u_fuel = (rho_f/rho_p - 1) * S_n * n
inline fn matchPhaseVelocity(
    u_val: f32,
    v_val: f32,
    phi_src: f32,
    phi_dst: f32,
    nx: f32,
    ny: f32,
    jump_vel: f32,
) struct { u: f32, v: f32 } {
    if ((phi_src <= 0.0) == (phi_dst <= 0.0)) {
        @branchHint(.likely);
        return .{ .u = u_val, .v = v_val };
    }
    if (phi_dst > 0.0) {
        // Fuel -> Product jump
        return .{ .u = u_val + jump_vel * nx, .v = v_val + jump_vel * ny };
    } else {
        // Product -> Fuel jump
        return .{ .u = u_val - jump_vel * nx, .v = v_val - jump_vel * ny };
    }
}

/// 2nd-order MacCormack (BFECC) Semi-Lagrangian scalar advection with local min/max clamp
pub fn advectScalarMacCormack(
    grid: *FireGrid,
    field: []f32,
    dt: f32,
    min_bound: f32,
    max_bound: f32,
) void {
    const scale = dt * INV_DX;

    // 1. Forward semi-Lagrangian pass: phi_hat = SL(phi, +dt)
    for (0..NY) |j| {
        const y = @as(f32, @floatFromInt(j)) + 0.5;
        for (0..NX) |i| {
            const x = @as(f32, @floatFromInt(i)) + 0.5;
            const ux = 0.5 * (grid.u[FireGrid.uIdx(i, j)] + grid.u[FireGrid.uIdx(i + 1, j)]);
            const vy = 0.5 * (grid.v[FireGrid.vIdx(i, j)] + grid.v[FireGrid.vIdx(i, j + 1)]);
            grid.s_tmp[FireGrid.cIdx(i, j)] = FireGrid.sampleCell(field, x - scale * ux, y - scale * vy);
        }
    }

    // 2. Reverse semi-Lagrangian error estimate: phi_rev = SL(phi_hat, -dt)
    for (0..NY) |j| {
        const y = @as(f32, @floatFromInt(j)) + 0.5;
        for (0..NX) |i| {
            const x = @as(f32, @floatFromInt(i)) + 0.5;
            const ux = 0.5 * (grid.u[FireGrid.uIdx(i, j)] + grid.u[FireGrid.uIdx(i + 1, j)]);
            const vy = 0.5 * (grid.v[FireGrid.vIdx(i, j)] + grid.v[FireGrid.vIdx(i, j + 1)]);
            grid.s_aux[FireGrid.cIdx(i, j)] = FireGrid.sampleCell(grid.s_tmp, x + scale * ux, y + scale * vy);
        }
    }

    // 3. MacCormack correction clamped by local 2x2 donor cell extrema (TVD-safe!)
    for (0..NY) |j| {
        const y = @as(f32, @floatFromInt(j)) + 0.5;
        for (0..NX) |i| {
            const x = @as(f32, @floatFromInt(i)) + 0.5;
            const k = FireGrid.cIdx(i, j);
            const ux = 0.5 * (grid.u[FireGrid.uIdx(i, j)] + grid.u[FireGrid.uIdx(i + 1, j)]);
            const vy = 0.5 * (grid.v[FireGrid.vIdx(i, j)] + grid.v[FireGrid.vIdx(i, j + 1)]);

            const bx = std.math.clamp(x - scale * ux - 0.5, 0.0, @as(f32, @floatFromInt(NX - 1)) - 1.0e-4);
            const by = std.math.clamp(y - scale * vy - 0.5, 0.0, @as(f32, @floatFromInt(NY - 1)) - 1.0e-4);
            const ix0: usize = @intFromFloat(bx);
            const iy0: usize = @intFromFloat(by);
            const ix1: usize = @min(ix0 + 1, NX - 1);
            const iy1: usize = @min(iy0 + 1, NY - 1);

            const n00 = field[FireGrid.cIdx(ix0, iy0)];
            const n10 = field[FireGrid.cIdx(ix1, iy0)];
            const n01 = field[FireGrid.cIdx(ix0, iy1)];
            const n11 = field[FireGrid.cIdx(ix1, iy1)];

            const lo = @min(@min(n00, n10), @min(n01, n11));
            const hi = @max(@max(n00, n10), @max(n01, n11));

            const corr = grid.s_tmp[k] + 0.5 * (field[k] - grid.s_aux[k]);
            grid.s_tmp[k] = std.math.clamp(std.math.clamp(corr, lo, hi), min_bound, max_bound);
        }
    }

    @memcpy(field, grid.s_tmp);
}

/// Ghost-Fluid Semi-Lagrangian Velocity Advection across the thin flame front
pub fn advectVelocityGFM(grid: *FireGrid, params: SimParams) void {
    const scale = params.dt * INV_DX;
    const jump_vel = (params.rho_fuel / params.rho_prod - 1.0) * params.burn_speed;

    // Advect staggered u-faces (i in 0..NX, j in 0..NY-1)
    for (0..NY) |j| {
        const y = @as(f32, @floatFromInt(j)) + 0.5;
        for (0..NX + 1) |i| {
            const x = @as(f32, @floatFromInt(i));
            const ui = FireGrid.uIdx(i, j);
            const u_vel = grid.u[ui];
            const v_vel = FireGrid.sampleV(grid.v, x, y);

            // Midpoint (RK2) backtrace
            const xm = x - 0.5 * scale * u_vel;
            const ym = y - 0.5 * scale * v_vel;
            const um = FireGrid.sampleU(grid.u, xm, ym);
            const vm = FireGrid.sampleV(grid.v, xm, ym);

            const xb = x - scale * um;
            const yb = y - scale * vm;

            const phi_dst = FireGrid.sampleCell(grid.phi, x, y);
            const phi_src = FireGrid.sampleCell(grid.phi, xb, yb);
            const u_src = FireGrid.sampleU(grid.u, xb, yb);
            const v_src = FireGrid.sampleV(grid.v, xb, yb);
            const nx = FireGrid.sampleCell(grid.nx_norm, x, y);
            const ny = FireGrid.sampleCell(grid.ny_norm, x, y);

            const matched = matchPhaseVelocity(u_src, v_src, phi_src, phi_dst, nx, ny, jump_vel);
            grid.u_tmp[ui] = std.math.clamp(matched.u, -12.0, 12.0);
        }
    }

    // Advect staggered v-faces (i in 0..NX-1, j in 0..NY)
    for (0..NY + 1) |j| {
        const y = @as(f32, @floatFromInt(j));
        for (0..NX) |i| {
            const x = @as(f32, @floatFromInt(i)) + 0.5;
            const vi = FireGrid.vIdx(i, j);
            const u_vel = FireGrid.sampleU(grid.u, x, y);
            const v_vel = grid.v[vi];

            const xm = x - 0.5 * scale * u_vel;
            const ym = y - 0.5 * scale * v_vel;
            const um = FireGrid.sampleU(grid.u, xm, ym);
            const vm = FireGrid.sampleV(grid.v, xm, ym);

            const xb = x - scale * um;
            const yb = y - scale * vm;

            const phi_dst = FireGrid.sampleCell(grid.phi, x, y);
            const phi_src = FireGrid.sampleCell(grid.phi, xb, yb);
            const u_src = FireGrid.sampleU(grid.u, xb, yb);
            const v_src = FireGrid.sampleV(grid.v, xb, yb);
            const nx = FireGrid.sampleCell(grid.nx_norm, x, y);
            const ny = FireGrid.sampleCell(grid.ny_norm, x, y);

            const matched = matchPhaseVelocity(u_src, v_src, phi_src, phi_dst, nx, ny, jump_vel);
            grid.v_tmp[vi] = std.math.clamp(matched.v, -12.0, 12.0);
        }
    }

    @memcpy(grid.u, grid.u_tmp);
    @memcpy(grid.v, grid.v_tmp);
    grid.enforceVelocityBoundaries(params.is_campfire);
}
