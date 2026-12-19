const types = @import("types.zig");
const grid = @import("grid.zig");
const kernel = @import("kernel.zig");

const M0 = types.PARTICLE_MASS;
const RHO0 = types.RHO0;
const H2 = types.H2;

pub const StepStats = struct {
    dt: f32,
    jacobi_iters: usize,
    mean_density_err: f32,
    max_pressure: f32,
};

/// Computes CFL-bounded adaptive timestep for IISPH (can take ~3-5x larger steps than WCSPH).
pub fn computeTimestep(sim: *const types.SimState) f32 {
    var max_v2: f32 = 0.0;
    var i: usize = 0;
    while (i < sim.n_fluid) : (i += 1) {
        const v2 = sim.vx[i] * sim.vx[i] + sim.vy[i] * sim.vy[i] + sim.vz[i] * sim.vz[i];
        if (v2 > max_v2) max_v2 = v2;
    }
    const max_v = @sqrt(max_v2);
    const dt_cfl = 0.4 * types.DX / @max(max_v, 1.5);
    return @max(0.002, @min(0.0055, dt_cfl));
}

/// Phase 1: Compute non-pressure forces (gravity, Morris/Cleary viscosity, cohesion, boundary friction)
/// and predict advection velocity v_adv.
fn predictAdvection(sim: *types.SimState, dt: f32) void {
    const nf = sim.n_fluid;
    const eps_visc: f32 = 0.01 * H2;
    const visc_coeff: f32 = 2.0 * 5.0 * types.VISCOSITY; // 2*(d+2)*nu for d=3
    const b_visc_coeff: f32 = 2.0 * 5.0 * types.BOUND_FRICTION;

    var i: usize = 0;
    while (i < nf) : (i += 1) {
        var ax: f32 = 0.0;
        var ay: f32 = types.GRAVITY_Y;
        var az: f32 = 0.0;

        const xi = sim.px[i];
        const yi = sim.py[i];
        const zi = sim.pz[i];
        const vxi = sim.vx[i];
        const vyi = sim.vy[i];
        const vzi = sim.vz[i];

        // Fluid-fluid viscosity & cohesion
        const fs = sim.fnbr_off[i];
        const fe = sim.fnbr_off[i + 1];
        var e = fs;
        while (e < fe) : (e += 1) {
            const j = sim.fnbr_idx[e];
            const dx = xi - sim.px[j];
            const dy = yi - sim.py[j];
            const dz = zi - sim.pz[j];
            const r2 = dx * dx + dy * dy + dz * dz;
            const dvx = vxi - sim.vx[j];
            const dvy = vyi - sim.vy[j];
            const dvz = vzi - sim.vz[j];

            const v_dot_r = dvx * dx + dvy * dy + dvz * dz;
            const factor = visc_coeff * (M0 / sim.rho[j]) * (v_dot_r / (r2 + eps_visc));
            ax += factor * sim.fnbr_wx[e];
            ay += factor * sim.fnbr_wy[e];
            az += factor * sim.fnbr_wz[e];

            // Gentle surface tension cohesion keeping splash droplets coherent
            if (r2 > 1.0e-6) {
                const inv_r = 1.0 / @sqrt(r2);
                const coh = -types.COHESION * M0 * inv_r;
                ax += coh * dx;
                ay += coh * dy;
                az += coh * dz;
            }
        }

        // Fluid-boundary viscous drag (static walls)
        const bs = sim.bnbr_off[i];
        const be = sim.bnbr_off[i + 1];
        var be_idx = bs;
        while (be_idx < be) : (be_idx += 1) {
            const b = sim.bnbr_idx[be_idx];
            const dx = xi - sim.bx[b];
            const dy = yi - sim.by[b];
            const dz = zi - sim.bz[b];
            const r2 = dx * dx + dy * dy + dz * dz;
            const v_dot_r = vxi * dx + vyi * dy + vzi * dz;
            if (v_dot_r < 0.0) {
                const factor = b_visc_coeff * sim.b_psi[b] * (v_dot_r / (r2 + eps_visc));
                ax += factor * sim.bnbr_wx[be_idx];
                ay += factor * sim.bnbr_wy[be_idx];
                az += factor * sim.bnbr_wz[be_idx];
            }
        }

        sim.ax[i] = ax;
        sim.ay[i] = ay;
        sim.az[i] = az;
        sim.vx_adv[i] = vxi + dt * ax;
        sim.vy_adv[i] = vyi + dt * ay;
        sim.vz_adv[i] = vzi + dt * az;
    }
}

/// Phase 2: Precompute d_ii, predicted density rho_adv, and Poisson matrix diagonal a_ii.
fn precomputePressureSystem(sim: *types.SimState, dt: f32) void {
    const nf = sim.n_fluid;
    const dt2 = dt * dt;

    // 2a. Compute d_ii = -dt^2 * (sum_j (m_j / rho_i^2) grad W_ij + sum_b (rho0 * psi_b / rho_i^2) grad W_ib)
    var i: usize = 0;
    while (i < nf) : (i += 1) {
        const inv_rho2 = 1.0 / (sim.rho[i] * sim.rho[i]);
        const coeff_f = -dt2 * M0 * inv_rho2;
        const coeff_b = -dt2 * RHO0 * inv_rho2;

        var dx_acc: f32 = 0.0;
        var dy_acc: f32 = 0.0;
        var dz_acc: f32 = 0.0;

        var e = sim.fnbr_off[i];
        const fe = sim.fnbr_off[i + 1];
        // Vectorized 4-wide accumulation across contiguous CSR gradient edges
        var vx4: types.Vec4f = @splat(0.0);
        var vy4: types.Vec4f = @splat(0.0);
        var vz4: types.Vec4f = @splat(0.0);
        while (e + 4 <= fe) : (e += 4) {
            vx4 += sim.fnbr_wx[e..][0..4].*;
            vy4 += sim.fnbr_wy[e..][0..4].*;
            vz4 += sim.fnbr_wz[e..][0..4].*;
        }
        dx_acc = @reduce(.Add, vx4);
        dy_acc = @reduce(.Add, vy4);
        dz_acc = @reduce(.Add, vz4);
        while (e < fe) : (e += 1) {
            dx_acc += sim.fnbr_wx[e];
            dy_acc += sim.fnbr_wy[e];
            dz_acc += sim.fnbr_wz[e];
        }
        dx_acc *= coeff_f;
        dy_acc *= coeff_f;
        dz_acc *= coeff_f;

        var bx_acc: f32 = 0.0;
        var by_acc: f32 = 0.0;
        var bz_acc: f32 = 0.0;
        var be_idx = sim.bnbr_off[i];
        const be = sim.bnbr_off[i + 1];
        while (be_idx < be) : (be_idx += 1) {
            const psi = sim.b_psi[sim.bnbr_idx[be_idx]];
            bx_acc += psi * sim.bnbr_wx[be_idx];
            by_acc += psi * sim.bnbr_wy[be_idx];
            bz_acc += psi * sim.bnbr_wz[be_idx];
        }

        sim.d_ii_x[i] = dx_acc + coeff_b * bx_acc;
        sim.d_ii_y[i] = dy_acc + coeff_b * by_acc;
        sim.d_ii_z[i] = dz_acc + coeff_b * bz_acc;
    }

    // 2b. Compute rho_adv and matrix diagonal a_ii, and warm-start pressure p = 0.5 * p_prev
    i = 0;
    while (i < nf) : (i += 1) {
        const vxi = sim.vx_adv[i];
        const vyi = sim.vy_adv[i];
        const vzi = sim.vz_adv[i];
        const diix = sim.d_ii_x[i];
        const diiy = sim.d_ii_y[i];
        const diiz = sim.d_ii_z[i];
        const inv_rho_i2 = 1.0 / (sim.rho[i] * sim.rho[i]);
        const dji_scale = dt2 * M0 * inv_rho_i2;

        var rho_adv_i = sim.rho[i];
        var a_ii_i: f32 = 0.0;

        var e = sim.fnbr_off[i];
        const fe = sim.fnbr_off[i + 1];
        while (e < fe) : (e += 1) {
            const j = sim.fnbr_idx[e];
            const wx = sim.fnbr_wx[e];
            const wy = sim.fnbr_wy[e];
            const wz = sim.fnbr_wz[e];

            // rho_adv += dt * m_j * (v_adv_i - v_adv_j) . grad W_ij
            const dv_dot_w = (vxi - sim.vx_adv[j]) * wx +
                (vyi - sim.vy_adv[j]) * wy +
                (vzi - sim.vz_adv[j]) * wz;
            rho_adv_i += dt * M0 * dv_dot_w;

            // d_ji = -dt^2 * (m_i / rho_i^2) * grad W_ji = +dt^2 * (m_i / rho_i^2) * grad W_ij
            const dji_x = dji_scale * wx;
            const dji_y = dji_scale * wy;
            const dji_z = dji_scale * wz;
            a_ii_i += M0 * ((diix - dji_x) * wx + (diiy - dji_y) * wy + (diiz - dji_z) * wz);
        }

        var be_idx = sim.bnbr_off[i];
        const be = sim.bnbr_off[i + 1];
        while (be_idx < be) : (be_idx += 1) {
            const b = sim.bnbr_idx[be_idx];
            const mb = RHO0 * sim.b_psi[b];
            const wx = sim.bnbr_wx[be_idx];
            const wy = sim.bnbr_wy[be_idx];
            const wz = sim.bnbr_wz[be_idx];

            rho_adv_i += dt * mb * (vxi * wx + vyi * wy + vzi * wz);
            a_ii_i += mb * (diix * wx + diiy * wy + diiz * wz);
        }

        sim.rho_adv[i] = rho_adv_i;
        sim.a_ii[i] = a_ii_i;
        sim.p[i] = 0.5 * sim.p[i];
    }
}

/// Phase 3: Diagonal-relaxed Jacobi solver for the global IISPH pressure Poisson system.
fn solvePressurePoisson(sim: *types.SimState, dt: f32) struct { iters: usize, err: f32, max_p: f32 } {
    const nf = sim.n_fluid;
    const dt2 = dt * dt;
    var iter: usize = 0;
    var avg_err: f32 = 1.0;
    var max_p: f32 = 0.0;

    while (iter < types.MAX_JACOBI_ITERS) : (iter += 1) {
        // Pass A: Compute sum_j d_ij * p_j = -dt^2 * sum_j (m_j / rho_j^2) * p_j * grad W_ij
        var i: usize = 0;
        while (i < nf) : (i += 1) {
            var sx: f32 = 0.0;
            var sy: f32 = 0.0;
            var sz: f32 = 0.0;

            var e = sim.fnbr_off[i];
            const fe = sim.fnbr_off[i + 1];
            while (e < fe) : (e += 1) {
                const j = sim.fnbr_idx[e];
                const pj = sim.p[j];
                if (pj != 0.0) {
                    const c = -dt2 * M0 * pj / (sim.rho[j] * sim.rho[j]);
                    sx += c * sim.fnbr_wx[e];
                    sy += c * sim.fnbr_wy[e];
                    sz += c * sim.fnbr_wz[e];
                }
            }
            sim.sum_dij_x[i] = sx;
            sim.sum_dij_y[i] = sy;
            sim.sum_dij_z[i] = sz;
        }

        // Pass B: Compute off-diagonal density contribution & relaxed Jacobi pressure update
        var err_sum: f32 = 0.0;
        max_p = 0.0;
        i = 0;
        while (i < nf) : (i += 1) {
            const sxi = sim.sum_dij_x[i];
            const syi = sim.sum_dij_y[i];
            const szi = sim.sum_dij_z[i];
            const pi = sim.p[i];
            const inv_rho_i2 = 1.0 / (sim.rho[i] * sim.rho[i]);
            const dji_pi_scale = dt2 * M0 * pi * inv_rho_i2;

            var sum_rhs: f32 = 0.0;
            var e = sim.fnbr_off[i];
            const fe = sim.fnbr_off[i + 1];
            while (e < fe) : (e += 1) {
                const j = sim.fnbr_idx[e];
                const pj = sim.p[j];
                const wx = sim.fnbr_wx[e];
                const wy = sim.fnbr_wy[e];
                const wz = sim.fnbr_wz[e];

                // d_ji * p_i = +dt^2 * (m_i / rho_i^2) * p_i * grad W_ij
                const rx = sxi - sim.d_ii_x[j] * pj - (sim.sum_dij_x[j] - dji_pi_scale * wx);
                const ry = syi - sim.d_ii_y[j] * pj - (sim.sum_dij_y[j] - dji_pi_scale * wy);
                const rz = szi - sim.d_ii_z[j] * pj - (sim.sum_dij_z[j] - dji_pi_scale * wz);
                sum_rhs += M0 * (rx * wx + ry * wy + rz * wz);
            }

            var be_idx = sim.bnbr_off[i];
            const be = sim.bnbr_off[i + 1];
            while (be_idx < be) : (be_idx += 1) {
                const b = sim.bnbr_idx[be_idx];
                const mb = RHO0 * sim.b_psi[b];
                sum_rhs += mb * (sxi * sim.bnbr_wx[be_idx] + syi * sim.bnbr_wy[be_idx] + szi * sim.bnbr_wz[be_idx]);
            }

            const aii = sim.a_ii[i];
            const b_i = RHO0 - sim.rho_adv[i];
            var p_new: f32 = 0.0;
            if (@abs(aii) > 1.0e-6) {
                p_new = (1.0 - types.OMEGA) * pi + (types.OMEGA / aii) * (b_i - sum_rhs);
                if (p_new < 0.0) p_new = 0.0;
                if (p_new > 2.5e5) p_new = 2.5e5;
            }
            sim.p_next[i] = p_new;
            if (p_new > max_p) max_p = p_new;

            // Predicted density compression error (clamped to positive compression only for free surface)
            const rho_pred = sim.rho_adv[i] + aii * p_new + sum_rhs;
            if (rho_pred > RHO0) {
                err_sum += (rho_pred - RHO0) / RHO0;
            }
        }

        @memcpy(sim.p[0..nf], sim.p_next[0..nf]);

        avg_err = err_sum / @as(f32, @floatFromInt(nf));
        if (iter + 1 >= types.MIN_JACOBI_ITERS and avg_err <= types.MAX_DENSITY_ERR) {
            return .{ .iters = iter + 1, .err = avg_err, .max_p = max_p };
        }
    }

    return .{ .iters = types.MAX_JACOBI_ITERS, .err = avg_err, .max_p = max_p };
}

/// Phase 4: Apply symmetric pressure gradient force and symplectic Euler position integration.
fn integratePressure(sim: *types.SimState, dt: f32) void {
    const nf = sim.n_fluid;
    const pad: f32 = 0.5 * types.DX;
    const min_x = types.DOM_MIN_X + pad;
    const max_x = types.DOM_MAX_X - pad;
    const min_y = types.DOM_MIN_Y + pad;
    const max_y = types.DOM_MAX_Y - pad;
    const min_z = types.DOM_MIN_Z + pad;
    const max_z = types.DOM_MAX_Z - pad;

    var i: usize = 0;
    while (i < nf) : (i += 1) {
        const pi_rho2 = sim.p[i] / (sim.rho[i] * sim.rho[i]);
        var apx: f32 = 0.0;
        var apy: f32 = 0.0;
        var apz: f32 = 0.0;

        var e = sim.fnbr_off[i];
        const fe = sim.fnbr_off[i + 1];
        while (e < fe) : (e += 1) {
            const j = sim.fnbr_idx[e];
            const pj_rho2 = sim.p[j] / (sim.rho[j] * sim.rho[j]);
            const coeff = -M0 * (pi_rho2 + pj_rho2);
            apx += coeff * sim.fnbr_wx[e];
            apy += coeff * sim.fnbr_wy[e];
            apz += coeff * sim.fnbr_wz[e];
        }

        var be_idx = sim.bnbr_off[i];
        const be = sim.bnbr_off[i + 1];
        while (be_idx < be) : (be_idx += 1) {
            const b = sim.bnbr_idx[be_idx];
            const coeff = -RHO0 * sim.b_psi[b] * pi_rho2;
            apx += coeff * sim.bnbr_wx[be_idx];
            apy += coeff * sim.bnbr_wy[be_idx];
            apz += coeff * sim.bnbr_wz[be_idx];
        }

        var vx = sim.vx_adv[i] + dt * apx;
        var vy = sim.vy_adv[i] + dt * apy;
        var vz = sim.vz_adv[i] + dt * apz;

        var px = sim.px[i] + dt * vx;
        var py = sim.py[i] + dt * vy;
        var pz = sim.pz[i] + dt * vz;

        // Safety containment within rigid tank walls
        if (px < min_x) {
            px = min_x;
            if (vx < 0.0) vx = -0.2 * vx;
        } else if (px > max_x) {
            px = max_x;
            if (vx > 0.0) vx = -0.2 * vx;
        }
        if (py < min_y) {
            py = min_y;
            if (vy < 0.0) vy = -0.2 * vy;
        } else if (py > max_y) {
            py = max_y;
            if (vy > 0.0) vy = -0.2 * vy;
        }
        if (pz < min_z) {
            pz = min_z;
            if (vz < 0.0) vz = -0.2 * vz;
        } else if (pz > max_z) {
            pz = max_z;
            if (vz > 0.0) vz = -0.2 * vz;
        }

        sim.vx[i] = vx;
        sim.vy[i] = vy;
        sim.vz[i] = vz;
        sim.px[i] = px;
        sim.py[i] = py;
        sim.pz[i] = pz;
    }
}

pub fn step(sim: *types.SimState, step_idx: usize) StepStats {
    if ((step_idx & 3) == 0) {
        grid.mortonSortFluid(sim);
    }
    grid.buildFluidGraphAndDensity(sim);
    const dt = computeTimestep(sim);
    predictAdvection(sim, dt);
    precomputePressureSystem(sim, dt);
    const solve = solvePressurePoisson(sim, dt);
    integratePressure(sim, dt);
    return .{
        .dt = dt,
        .jacobi_iters = solve.iters,
        .mean_density_err = solve.err,
        .max_pressure = solve.max_p,
    };
}
