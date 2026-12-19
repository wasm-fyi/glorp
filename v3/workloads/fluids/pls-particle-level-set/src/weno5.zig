const std = @import("std");
const types = @import("types.zig");
const PlsGrid = types.PlsGrid;
const F32x4 = types.F32x4;

/// 5th-order WENO (Jiang & Peng 2000) reconstruction of a one-sided derivative
/// from 5 sequential first-order differences (v1, v2, v3, v4, v5).
inline fn weno5(v1: f32, v2: f32, v3: f32, v4: f32, v5: f32) f32 {
    const d0 = v1 - 2.0 * v2 + v3;
    const d1 = v1 - 4.0 * v2 + 3.0 * v3;
    const s1 = (13.0 / 12.0) * d0 * d0 + 0.25 * d1 * d1;

    const e0 = v2 - 2.0 * v3 + v4;
    const e1 = v2 - v4;
    const s2 = (13.0 / 12.0) * e0 * e0 + 0.25 * e1 * e1;

    const f0 = v3 - 2.0 * v4 + v5;
    const f1 = 3.0 * v3 - 4.0 * v4 + v5;
    const s3 = (13.0 / 12.0) * f0 * f0 + 0.25 * f1 * f1;

    const eps: f32 = 1e-6;
    const a1 = 0.1 / ((s1 + eps) * (s1 + eps));
    const a2 = 0.6 / ((s2 + eps) * (s2 + eps));
    const a3 = 0.3 / ((s3 + eps) * (s3 + eps));
    const inv_sum = 1.0 / (a1 + a2 + a3);

    const w1 = a1 * inv_sum;
    const w2 = a2 * inv_sum;
    const w3 = a3 * inv_sum;

    const q1 = (1.0 / 3.0) * v1 - (7.0 / 6.0) * v2 + (11.0 / 6.0) * v3;
    const q2 = -(1.0 / 6.0) * v2 + (5.0 / 6.0) * v3 + (1.0 / 3.0) * v4;
    const q3 = (1.0 / 3.0) * v3 + (5.0 / 6.0) * v4 - (1.0 / 6.0) * v5;

    return w1 * q1 + w2 * q2 + w3 * q3;
}

inline fn sampleClamped(phi: []const f32, ix: isize, iy: isize, iz: isize) f32 {
    return phi[types.idx3(
        types.clampIdx(ix, types.NX),
        types.clampIdx(iy, types.NY),
        types.clampIdx(iz, types.NZ),
    )];
}

/// Evaluate L(phi) = -(u * dphi/dx + v * dphi/dy + w * dphi/dz) using 5th-order WENO upwinding.
fn computeAdvectionRhs(phi: []const f32, u: []const f32, v: []const f32, w: []const f32, rhs: []f32) void {
    const inv_dx = types.INV_DX;

    for (0..types.NZ) |iz_u| {
        const iz: isize = @intCast(iz_u);
        for (0..types.NY) |iy_u| {
            const iy: isize = @intCast(iy_u);
            for (0..types.NX) |ix_u| {
                const ix: isize = @intCast(ix_u);
                const id = types.idx3(ix_u, iy_u, iz_u);

                const ux = u[id];
                const uy = v[id];
                const uz = w[id];

                // X derivative via WENO5
                const dphidx = blk: {
                    const p_m3 = sampleClamped(phi, ix - 3, iy, iz);
                    const p_m2 = sampleClamped(phi, ix - 2, iy, iz);
                    const p_m1 = sampleClamped(phi, ix - 1, iy, iz);
                    const p_0 = phi[id];
                    const p_p1 = sampleClamped(phi, ix + 1, iy, iz);
                    const p_p2 = sampleClamped(phi, ix + 2, iy, iz);
                    const p_p3 = sampleClamped(phi, ix + 3, iy, iz);
                    if (ux >= 0.0) {
                        break :blk weno5(
                            (p_m2 - p_m3) * inv_dx,
                            (p_m1 - p_m2) * inv_dx,
                            (p_0 - p_m1) * inv_dx,
                            (p_p1 - p_0) * inv_dx,
                            (p_p2 - p_p1) * inv_dx,
                        );
                    } else {
                        break :blk weno5(
                            (p_p3 - p_p2) * inv_dx,
                            (p_p2 - p_p1) * inv_dx,
                            (p_p1 - p_0) * inv_dx,
                            (p_0 - p_m1) * inv_dx,
                            (p_m1 - p_m2) * inv_dx,
                        );
                    }
                };

                // Y derivative via WENO5
                const dphidy = blk: {
                    const p_m3 = sampleClamped(phi, ix, iy - 3, iz);
                    const p_m2 = sampleClamped(phi, ix, iy - 2, iz);
                    const p_m1 = sampleClamped(phi, ix, iy - 1, iz);
                    const p_0 = phi[id];
                    const p_p1 = sampleClamped(phi, ix, iy + 1, iz);
                    const p_p2 = sampleClamped(phi, ix, iy + 2, iz);
                    const p_p3 = sampleClamped(phi, ix, iy + 3, iz);
                    if (uy >= 0.0) {
                        break :blk weno5(
                            (p_m2 - p_m3) * inv_dx,
                            (p_m1 - p_m2) * inv_dx,
                            (p_0 - p_m1) * inv_dx,
                            (p_p1 - p_0) * inv_dx,
                            (p_p2 - p_p1) * inv_dx,
                        );
                    } else {
                        break :blk weno5(
                            (p_p3 - p_p2) * inv_dx,
                            (p_p2 - p_p1) * inv_dx,
                            (p_p1 - p_0) * inv_dx,
                            (p_0 - p_m1) * inv_dx,
                            (p_m1 - p_m2) * inv_dx,
                        );
                    }
                };

                // Z derivative via WENO5
                const dphidz = blk: {
                    const p_m3 = sampleClamped(phi, ix, iy, iz - 3);
                    const p_m2 = sampleClamped(phi, ix, iy, iz - 2);
                    const p_m1 = sampleClamped(phi, ix, iy, iz - 1);
                    const p_0 = phi[id];
                    const p_p1 = sampleClamped(phi, ix, iy, iz + 1);
                    const p_p2 = sampleClamped(phi, ix, iy, iz + 2);
                    const p_p3 = sampleClamped(phi, ix, iy, iz + 3);
                    if (uz >= 0.0) {
                        break :blk weno5(
                            (p_m2 - p_m3) * inv_dx,
                            (p_m1 - p_m2) * inv_dx,
                            (p_0 - p_m1) * inv_dx,
                            (p_p1 - p_0) * inv_dx,
                            (p_p2 - p_p1) * inv_dx,
                        );
                    } else {
                        break :blk weno5(
                            (p_p3 - p_p2) * inv_dx,
                            (p_p2 - p_p1) * inv_dx,
                            (p_p1 - p_0) * inv_dx,
                            (p_0 - p_m1) * inv_dx,
                            (p_m1 - p_m2) * inv_dx,
                        );
                    }
                };

                rhs[id] = -(ux * dphidx + uy * dphidy + uz * dphidz);
            }
        }
    }
}

/// 3rd-order TVD Runge-Kutta (RK3) advection of level-set phi using SIMD combinations.
pub fn advectLevelSetWeno5Rk3(grid: *PlsGrid, dt: f32) void {
    const n = types.NCELLS;
    const vdt: F32x4 = @splat(dt);

    // Stage 1: phi1 = phi + dt * L(phi)
    computeAdvectionRhs(grid.phi, grid.u, grid.v, grid.w, grid.phi_rhs);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const p: F32x4 = grid.phi[i..][0..4].*;
        const r: F32x4 = grid.phi_rhs[i..][0..4].*;
        grid.phi_stage1[i..][0..4].* = @mulAdd(F32x4, vdt, r, p);
    }

    // Stage 2: phi2 = 0.75 * phi + 0.25 * (phi1 + dt * L(phi1))
    computeAdvectionRhs(grid.phi_stage1, grid.u, grid.v, grid.w, grid.phi_rhs);
    const v075: F32x4 = @splat(0.75);
    const v025: F32x4 = @splat(0.25);
    i = 0;
    while (i + 4 <= n) : (i += 4) {
        const p0: F32x4 = grid.phi[i..][0..4].*;
        const p1: F32x4 = grid.phi_stage1[i..][0..4].*;
        const r1: F32x4 = grid.phi_rhs[i..][0..4].*;
        const step1 = @mulAdd(F32x4, vdt, r1, p1);
        grid.phi_stage2[i..][0..4].* = @mulAdd(F32x4, v075, p0, v025 * step1);
    }

    // Stage 3: phi_next = (1/3) * phi + (2/3) * (phi2 + dt * L(phi2))
    computeAdvectionRhs(grid.phi_stage2, grid.u, grid.v, grid.w, grid.phi_rhs);
    const v13: F32x4 = @splat(1.0 / 3.0);
    const v23: F32x4 = @splat(2.0 / 3.0);
    i = 0;
    while (i + 4 <= n) : (i += 4) {
        const p0: F32x4 = grid.phi[i..][0..4].*;
        const p2: F32x4 = grid.phi_stage2[i..][0..4].*;
        const r2: F32x4 = grid.phi_rhs[i..][0..4].*;
        const step2 = @mulAdd(F32x4, vdt, r2, p2);
        grid.phi[i..][0..4].* = @mulAdd(F32x4, v13, p0, v23 * step2);
    }
}

/// Sussman-Smereka-Osher PDE reinitialization with Godunov upwind Hamiltonian:
///   phi_tau + S(phi_0) * (|grad(phi)| - 1) = 0
pub fn reinitializeGodunov(grid: *PlsGrid, iters: usize) void {
    @memcpy(grid.phi_orig, grid.phi);
    const dtau: f32 = 0.35 * types.DX;
    const dx2: f32 = types.DX * types.DX;
    const inv_dx: f32 = types.INV_DX;

    for (0..iters) |_| {
        for (0..types.NZ) |iz_u| {
            const iz: isize = @intCast(iz_u);
            for (0..types.NY) |iy_u| {
                const iy: isize = @intCast(iy_u);
                for (0..types.NX) |ix_u| {
                    const ix: isize = @intCast(ix_u);
                    const id = types.idx3(ix_u, iy_u, iz_u);
                    const p0 = grid.phi_orig[id];
                    const p = grid.phi[id];

                    const s = p0 / @sqrt(p0 * p0 + dx2);

                    const dx_m = (p - sampleClamped(grid.phi, ix - 1, iy, iz)) * inv_dx;
                    const dx_p = (sampleClamped(grid.phi, ix + 1, iy, iz) - p) * inv_dx;
                    const dy_m = (p - sampleClamped(grid.phi, ix, iy - 1, iz)) * inv_dx;
                    const dy_p = (sampleClamped(grid.phi, ix, iy + 1, iz) - p) * inv_dx;
                    const dz_m = (p - sampleClamped(grid.phi, ix, iy, iz - 1)) * inv_dx;
                    const dz_p = (sampleClamped(grid.phi, ix, iy, iz + 1) - p) * inv_dx;

                    const gx2 = if (p0 > 0.0)
                        @max(@max(dx_m, 0.0) * @max(dx_m, 0.0), @min(dx_p, 0.0) * @min(dx_p, 0.0))
                    else
                        @max(@min(dx_m, 0.0) * @min(dx_m, 0.0), @max(dx_p, 0.0) * @max(dx_p, 0.0));

                    const gy2 = if (p0 > 0.0)
                        @max(@max(dy_m, 0.0) * @max(dy_m, 0.0), @min(dy_p, 0.0) * @min(dy_p, 0.0))
                    else
                        @max(@min(dy_m, 0.0) * @min(dy_m, 0.0), @max(dy_p, 0.0) * @max(dy_p, 0.0));

                    const gz2 = if (p0 > 0.0)
                        @max(@max(dz_m, 0.0) * @max(dz_m, 0.0), @min(dz_p, 0.0) * @min(dz_p, 0.0))
                    else
                        @max(@min(dz_m, 0.0) * @min(dz_m, 0.0), @max(dz_p, 0.0) * @max(dz_p, 0.0));

                    const grad_mag = @sqrt(gx2 + gy2 + gz2);
                    grid.phi_stage1[id] = p - dtau * s * (grad_mag - 1.0);
                }
            }
        }
        @memcpy(grid.phi, grid.phi_stage1);
    }
}
