const std = @import("std");
const g = @import("grid.zig");

const NX = g.NX;
const NY = g.NY;
const NCELLS = g.NCELLS;
const DX = g.DX;
const INV_DX = g.INV_DX;
const FireGrid = g.FireGrid;
const SimParams = g.SimParams;

/// Ghost-Fluid sub-cell face inverse density 1/rho_eff across flame boundary
inline fn faceInvDensity(phi_a: f32, phi_b: f32, rho_f: f32, rho_p: f32) f32 {
    if (phi_a <= 0.0 and phi_b <= 0.0) {
        return 1.0 / rho_f;
    } else if (phi_a > 0.0 and phi_b > 0.0) {
        @branchHint(.likely);
        return 1.0 / rho_p;
    } else {
        // Sub-cell linear intersection fraction theta in [0, 1]
        const theta = @abs(phi_a) / (@abs(phi_a) + @abs(phi_b) + 1.0e-12);
        const rho_eff = if (phi_a <= 0.0)
            theta * rho_f + (1.0 - theta) * rho_p
        else
            theta * rho_p + (1.0 - theta) * rho_f;
        return 1.0 / rho_eff;
    }
}

/// Apply symmetric positive-definite variable-density Poisson operator A * x -> out
fn applyPoissonOp(grid: *const FireGrid, x: []const f32, out: []f32, params: SimParams) void {
    const scale = params.dt * INV_DX * INV_DX;
    const rho_f = params.rho_fuel;
    const rho_p = params.rho_prod;

    for (0..NY) |j| {
        for (0..NX) |i| {
            const k = FireGrid.cIdx(i, j);
            const pc = x[k];
            const phi_c = grid.phi[k];
            var diag: f32 = 0.0;
            var off: f32 = 0.0;

            if (i > 0) {
                const kl = FireGrid.cIdx(i - 1, j);
                const w = faceInvDensity(phi_c, grid.phi[kl], rho_f, rho_p) * scale;
                diag += w;
                off += w * x[kl];
            }
            if (i + 1 < NX) {
                const kr = FireGrid.cIdx(i + 1, j);
                const w = faceInvDensity(phi_c, grid.phi[kr], rho_f, rho_p) * scale;
                diag += w;
                off += w * x[kr];
            }
            if (j > 0) {
                const kb = FireGrid.cIdx(i, j - 1);
                const w = faceInvDensity(phi_c, grid.phi[kb], rho_f, rho_p) * scale;
                diag += w;
                off += w * x[kb];
            }
            if (j + 1 < NY) {
                const kt = FireGrid.cIdx(i, j + 1);
                const w = faceInvDensity(phi_c, grid.phi[kt], rho_f, rho_p) * scale;
                diag += w;
                off += w * x[kt];
            } else {
                // Open-top Dirichlet p = 0 boundary condition
                const w = (1.0 / rho_p) * scale;
                diag += w;
            }

            out[k] = diag * pc - off;
        }
    }
}

/// Variable-Density Ghost-Fluid Pressure Projection (Nguyen-Fedkiw 2002)
/// Embeds both normal expansion velocity jump [u.n] and pressure jump [p]
/// directly across the phi = 0 thin flame interface, then solves with Jacobi PCG.
pub fn projectPressureGFM(grid: *FireGrid, params: SimParams, max_iters: usize) u32 {
    const rho_f = params.rho_fuel;
    const rho_p = params.rho_prod;
    const rho_ratio = rho_f / rho_p;
    const jump_vel = (rho_ratio - 1.0) * params.burn_speed;
    const jump_p = rho_f * (rho_ratio - 1.0) * params.burn_speed * params.burn_speed;
    const scale = params.dt * INV_DX * INV_DX;

    // 1. Assemble negative divergence RHS + Ghost-Fluid jump corrections + Jacobi diagonal
    for (0..NY) |j| {
        for (0..NX) |i| {
            const k = FireGrid.cIdx(i, j);
            const phi_c = grid.phi[k];
            const div_u = (grid.u[FireGrid.uIdx(i + 1, j)] - grid.u[FireGrid.uIdx(i, j)] +
                grid.v[FireGrid.vIdx(i, j + 1)] - grid.v[FireGrid.vIdx(i, j)]) * INV_DX;

            var rhs_val = -div_u;
            var diag: f32 = 0.0;

            // Left face
            if (i > 0) {
                const kl = FireGrid.cIdx(i - 1, j);
                const phi_l = grid.phi[kl];
                const inv_r = faceInvDensity(phi_c, phi_l, rho_f, rho_p);
                diag += inv_r * scale;
                if ((phi_c <= 0.0) != (phi_l <= 0.0)) {
                    @branchHint(.unlikely);
                    const sgn: f32 = if (phi_c <= 0.0) 1.0 else -1.0;
                    rhs_val += sgn * jump_vel * @abs(grid.nx_norm[k]) * INV_DX;
                    rhs_val += sgn * inv_r * scale * jump_p;
                }
            }
            // Right face
            if (i + 1 < NX) {
                const kr = FireGrid.cIdx(i + 1, j);
                const phi_r = grid.phi[kr];
                const inv_r = faceInvDensity(phi_c, phi_r, rho_f, rho_p);
                diag += inv_r * scale;
                if ((phi_c <= 0.0) != (phi_r <= 0.0)) {
                    @branchHint(.unlikely);
                    const sgn: f32 = if (phi_c <= 0.0) 1.0 else -1.0;
                    rhs_val += sgn * jump_vel * @abs(grid.nx_norm[k]) * INV_DX;
                    rhs_val += sgn * inv_r * scale * jump_p;
                }
            }
            // Bottom face
            if (j > 0) {
                const kb = FireGrid.cIdx(i, j - 1);
                const phi_b = grid.phi[kb];
                const inv_r = faceInvDensity(phi_c, phi_b, rho_f, rho_p);
                diag += inv_r * scale;
                if ((phi_c <= 0.0) != (phi_b <= 0.0)) {
                    @branchHint(.unlikely);
                    const sgn: f32 = if (phi_c <= 0.0) 1.0 else -1.0;
                    rhs_val += sgn * jump_vel * @abs(grid.ny_norm[k]) * INV_DX;
                    rhs_val += sgn * inv_r * scale * jump_p;
                }
            }
            // Top face
            if (j + 1 < NY) {
                const kt = FireGrid.cIdx(i, j + 1);
                const phi_t = grid.phi[kt];
                const inv_r = faceInvDensity(phi_c, phi_t, rho_f, rho_p);
                diag += inv_r * scale;
                if ((phi_c <= 0.0) != (phi_t <= 0.0)) {
                    @branchHint(.unlikely);
                    const sgn: f32 = if (phi_c <= 0.0) 1.0 else -1.0;
                    rhs_val += sgn * jump_vel * @abs(grid.ny_norm[k]) * INV_DX;
                    rhs_val += sgn * inv_r * scale * jump_p;
                }
            } else {
                diag += (1.0 / rho_p) * scale;
            }

            grid.rhs[k] = rhs_val;
            grid.cg_diag[k] = if (diag > 1.0e-8) 1.0 / diag else 1.0;
        }
    }

    // 2. Warm-started Jacobi Preconditioned Conjugate Gradient (PCG)
    applyPoissonOp(grid, grid.pressure, grid.cg_ap, params);

    var rz_old: f32 = 0.0;
    for (0..NCELLS) |k| {
        const r_val = grid.rhs[k] - grid.cg_ap[k];
        const z_val = r_val * grid.cg_diag[k];
        grid.cg_r[k] = r_val;
        grid.cg_z[k] = z_val;
        grid.cg_p[k] = z_val;
        rz_old += r_val * z_val;
    }

    var iters: u32 = 0;
    while (iters < max_iters) : (iters += 1) {
        if (rz_old < 1.0e-9) {
            @branchHint(.unlikely);
            break;
        }
        applyPoissonOp(grid, grid.cg_p, grid.cg_ap, params);

        var p_ap: f32 = 0.0;
        for (0..NCELLS) |k| {
            p_ap += grid.cg_p[k] * grid.cg_ap[k];
        }
        if (p_ap <= 1.0e-12) break;

        const alpha = rz_old / p_ap;
        var rz_new: f32 = 0.0;

        for (0..NCELLS) |k| {
            grid.pressure[k] += alpha * grid.cg_p[k];
            const r_next = grid.cg_r[k] - alpha * grid.cg_ap[k];
            const z_next = r_next * grid.cg_diag[k];
            grid.cg_r[k] = r_next;
            grid.cg_z[k] = z_next;
            rz_new += r_next * z_next;
        }

        const beta = rz_new / rz_old;
        for (0..NCELLS) |k| {
            grid.cg_p[k] = grid.cg_z[k] + beta * grid.cg_p[k];
        }
        rz_old = rz_new;
    }

    // 3. Project staggered MAC velocities with Ghost-Fluid pressure jump correction
    const grad_scale = params.dt * INV_DX;
    for (0..NY) |j| {
        for (1..NX) |i| {
            const kl = FireGrid.cIdx(i - 1, j);
            const kr = FireGrid.cIdx(i, j);
            const phi_l = grid.phi[kl];
            const phi_r = grid.phi[kr];
            const inv_r = faceInvDensity(phi_l, phi_r, rho_f, rho_p);
            var dp = grid.pressure[kr] - grid.pressure[kl];
            if ((phi_l <= 0.0) != (phi_r <= 0.0)) {
                dp += if (phi_r > 0.0) jump_p else -jump_p;
            }
            grid.u[FireGrid.uIdx(i, j)] -= grad_scale * inv_r * dp;
        }
    }

    for (1..NY) |j| {
        for (0..NX) |i| {
            const kb = FireGrid.cIdx(i, j - 1);
            const kt = FireGrid.cIdx(i, j);
            const phi_b = grid.phi[kb];
            const phi_t = grid.phi[kt];
            const inv_r = faceInvDensity(phi_b, phi_t, rho_f, rho_p);
            var dp = grid.pressure[kt] - grid.pressure[kb];
            if ((phi_b <= 0.0) != (phi_t <= 0.0)) {
                dp += if (phi_t > 0.0) jump_p else -jump_p;
            }
            grid.v[FireGrid.vIdx(i, j)] -= grad_scale * inv_r * dp;
        }
    }

    grid.enforceVelocityBoundaries(params.is_campfire);
    return iters;
}
