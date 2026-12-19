const std = @import("std");
const g = @import("grid.zig");

const NX = g.NX;
const NY = g.NY;
const DX = g.DX;
const INV_DX = g.INV_DX;
const FireGrid = g.FireGrid;
const SimParams = g.SimParams;

/// Compute flame surface unit normals n = grad(phi)/|grad(phi)| and curvature kappa = div(n)
pub fn computeNormalsAndCurvature(grid: *FireGrid) void {
    for (0..NY) |j| {
        const jm = if (j > 0) j - 1 else 0;
        const jp = if (j + 1 < NY) j + 1 else NY - 1;
        for (0..NX) |i| {
            const im = if (i > 0) i - 1 else 0;
            const ip = if (i + 1 < NX) i + 1 else NX - 1;
            const k = FireGrid.cIdx(i, j);

            const dpx = (grid.phi[FireGrid.cIdx(ip, j)] - grid.phi[FireGrid.cIdx(im, j)]) * (0.5 * INV_DX);
            const dpy = (grid.phi[FireGrid.cIdx(i, jp)] - grid.phi[FireGrid.cIdx(i, jm)]) * (0.5 * INV_DX);
            const mag = @sqrt(dpx * dpx + dpy * dpy + 1.0e-10);
            const inv_mag = 1.0 / mag;
            grid.nx_norm[k] = dpx * inv_mag;
            grid.ny_norm[k] = dpy * inv_mag;
        }
    }

    for (0..NY) |j| {
        const jm = if (j > 0) j - 1 else 0;
        const jp = if (j + 1 < NY) j + 1 else NY - 1;
        for (0..NX) |i| {
            const im = if (i > 0) i - 1 else 0;
            const ip = if (i + 1 < NX) i + 1 else NX - 1;
            const k = FireGrid.cIdx(i, j);

            const dnx = (grid.nx_norm[FireGrid.cIdx(ip, j)] - grid.nx_norm[FireGrid.cIdx(im, j)]) * (0.5 * INV_DX);
            const dny = (grid.ny_norm[FireGrid.cIdx(i, jp)] - grid.ny_norm[FireGrid.cIdx(i, jm)]) * (0.5 * INV_DX);
            grid.curv[k] = std.math.clamp(dnx + dny, -0.5 * INV_DX, 0.5 * INV_DX);
        }
    }
}

/// 2nd-order ENO one-sided derivative helper
inline fn enoDeriv(d1: f32, d2_left: f32, d2_right: f32, sign: f32) f32 {
    const chosen = if (@abs(d2_left) < @abs(d2_right)) d2_left else d2_right;
    return d1 + sign * 0.5 * chosen;
}

/// Advance thin-flame level set via Nguyen-Fedkiw Hamilton-Jacobi equation:
///   d(phi)/dt + u_fuel . grad(phi) + S_n(kappa) * |grad(phi)| = 0
/// Fuel-side velocity u_fuel is recovered by subtracting the expansion jump
/// whenever a cell lies on the hot-product side (phi > 0).
pub fn advanceLevelSet(grid: *FireGrid, params: SimParams) void {
    computeNormalsAndCurvature(grid);

    const rho_ratio = params.rho_fuel / params.rho_prod;
    const jump_vel = (rho_ratio - 1.0) * params.burn_speed;
    const markstein = 0.008;

    for (0..NY) |j| {
        const jm1 = if (j > 0) j - 1 else 0;
        const jm2 = if (j > 1) j - 2 else 0;
        const jp1 = if (j + 1 < NY) j + 1 else NY - 1;
        const jp2 = if (j + 2 < NY) j + 2 else NY - 1;

        for (0..NX) |i| {
            const im1 = if (i > 0) i - 1 else 0;
            const im2 = if (i > 1) i - 2 else 0;
            const ip1 = if (i + 1 < NX) i + 1 else NX - 1;
            const ip2 = if (i + 2 < NX) i + 2 else NX - 1;

            const k = FireGrid.cIdx(i, j);
            const p0 = grid.phi[k];

            // Cell-centered velocity from staggered MAC faces
            var ux = 0.5 * (grid.u[FireGrid.uIdx(i, j)] + grid.u[FireGrid.uIdx(i + 1, j)]);
            var vy = 0.5 * (grid.v[FireGrid.vIdx(i, j)] + grid.v[FireGrid.vIdx(i, j + 1)]);

            // Recover fuel-side velocity u_f across thin flame discontinuity
            if (p0 > 0.0) {
                @branchHint(.likely);
                ux -= jump_vel * grid.nx_norm[k];
                vy -= jump_vel * grid.ny_norm[k];
            }

            // 2nd-order HJ-ENO one-sided differences along X
            const pm2 = grid.phi[FireGrid.cIdx(im2, j)];
            const pm1 = grid.phi[FireGrid.cIdx(im1, j)];
            const pp1 = grid.phi[FireGrid.cIdx(ip1, j)];
            const pp2 = grid.phi[FireGrid.cIdx(ip2, j)];

            const d1_xm = (p0 - pm1) * INV_DX;
            const d1_xp = (pp1 - p0) * INV_DX;
            const d2_xm = (p0 - 2.0 * pm1 + pm2) * INV_DX;
            const d2_x0 = (pp1 - 2.0 * p0 + pm1) * INV_DX;
            const d2_xp = (pp2 - 2.0 * pp1 + p0) * INV_DX;
            const dx_m = enoDeriv(d1_xm, d2_xm, d2_x0, 1.0);
            const dx_p = enoDeriv(d1_xp, d2_x0, d2_xp, -1.0);

            // 2nd-order HJ-ENO one-sided differences along Y
            const qm2 = grid.phi[FireGrid.cIdx(i, jm2)];
            const qm1 = grid.phi[FireGrid.cIdx(i, jm1)];
            const qp1 = grid.phi[FireGrid.cIdx(i, jp1)];
            const qp2 = grid.phi[FireGrid.cIdx(i, jp2)];

            const d1_ym = (p0 - qm1) * INV_DX;
            const d1_yp = (qp1 - p0) * INV_DX;
            const d2_ym = (p0 - 2.0 * qm1 + qm2) * INV_DX;
            const d2_y0 = (qp1 - 2.0 * p0 + qm1) * INV_DX;
            const d2_yp = (qp2 - 2.0 * qp1 + p0) * INV_DX;
            const dy_m = enoDeriv(d1_ym, d2_ym, d2_y0, 1.0);
            const dy_p = enoDeriv(d1_yp, d2_y0, d2_yp, -1.0);

            // Upwind advection term u_f . grad(phi)
            const gx = if (ux >= 0.0) dx_m else dx_p;
            const gy = if (vy >= 0.0) dy_m else dy_p;
            const adv = ux * gx + vy * gy;

            // Godunov upwind |grad(phi)| for outward-burning flame speed S_n > 0
            // (burning shrinks fuel region phi <= 0 -> phi increases at rate +S_n |grad phi|)
            const sn_eff = @max(0.05 * params.burn_speed, params.burn_speed * (1.0 - markstein * grid.curv[k]));
            const a = @max(dx_m, 0.0);
            const b = @min(dx_p, 0.0);
            const c = @max(dy_m, 0.0);
            const d = @min(dy_p, 0.0);
            const grad_mag = @sqrt(@max(a * a, b * b) + @max(c * c, d * d));

            grid.phi_tmp[k] = p0 - params.dt * (adv - sn_eff * grad_mag);
        }
    }

    @memcpy(grid.phi, grid.phi_tmp);
}

/// Sussman PDE Reinitialization: keeps |grad(phi)| = 1 while locking the phi = 0 contour
pub fn reinitializeLevelSet(grid: *FireGrid, iterations: usize) void {
    @memcpy(grid.phi0, grid.phi);
    const dtau = 0.42 * DX;
    const eps_sq = DX * DX;

    for (0..iterations) |_| {
        for (0..NY) |j| {
            const jm = if (j > 0) j - 1 else 0;
            const jp = if (j + 1 < NY) j + 1 else NY - 1;
            for (0..NX) |i| {
                const im = if (i > 0) i - 1 else 0;
                const ip = if (i + 1 < NX) i + 1 else NX - 1;
                const k = FireGrid.cIdx(i, j);

                const p = grid.phi[k];
                const p0 = grid.phi0[k];
                const sgn = p0 / @sqrt(p0 * p0 + eps_sq);

                const a = (p - grid.phi[FireGrid.cIdx(im, j)]) * INV_DX;
                const b = (grid.phi[FireGrid.cIdx(ip, j)] - p) * INV_DX;
                const c = (p - grid.phi[FireGrid.cIdx(i, jm)]) * INV_DX;
                const d = (grid.phi[FireGrid.cIdx(i, jp)] - p) * INV_DX;

                var g_sq: f32 = 0.0;
                if (p0 > 0.0) {
                    const ap = @max(a, 0.0);
                    const bm = @min(b, 0.0);
                    const cp = @max(c, 0.0);
                    const dm = @min(d, 0.0);
                    g_sq = @max(ap * ap, bm * bm) + @max(cp * cp, dm * dm);
                } else {
                    const am = @min(a, 0.0);
                    const bp = @max(b, 0.0);
                    const cm = @min(c, 0.0);
                    const dp = @max(d, 0.0);
                    g_sq = @max(am * am, bp * bp) + @max(cm * cm, dp * dp);
                }

                grid.phi_tmp[k] = p - dtau * sgn * (@sqrt(g_sq) - 1.0);
            }
        }
        @memcpy(grid.phi, grid.phi_tmp);
    }
    computeNormalsAndCurvature(grid);
}
