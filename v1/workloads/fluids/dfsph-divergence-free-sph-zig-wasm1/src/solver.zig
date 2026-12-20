const sph = @import("sph.zig");
const Vec4 = sph.Vec4;

pub const SolveStats = struct {
    div_iters: u32,
    dens_iters: u32,
    mean_dens_err: f32,
    mean_div_err: f32,
};

fn computeDensityDerivative(s: *sph.SphState) void {
    const mass_v: Vec4 = @splat(sph.MASS);

    for (0..sph.NUM_PARTICLES) |i| {
        const cnt: usize = s.nbr_cnt[i];
        const base = i * sph.MAX_NEIGHBORS;
        const vxi: Vec4 = @splat(s.vx[i]);
        const vyi: Vec4 = @splat(s.vy[i]);

        var v_acc: Vec4 = @splat(0.0);
        var k: usize = 0;
        while (k < cnt) : (k += 4) {
            const j0 = s.nbr_idx[base + k];
            const j1 = s.nbr_idx[base + k + 1];
            const j2 = s.nbr_idx[base + k + 2];
            const j3 = s.nbr_idx[base + k + 3];

            const vxj: Vec4 = .{ s.vx[j0], s.vx[j1], s.vx[j2], s.vx[j3] };
            const vyj: Vec4 = .{ s.vy[j0], s.vy[j1], s.vy[j2], s.vy[j3] };
            const gx: Vec4 = s.nbr_gx[base + k ..][0..4].*;
            const gy: Vec4 = s.nbr_gy[base + k ..][0..4].*;

            v_acc += ((vxi - vxj) * gx + (vyi - vyj) * gy) * mass_v;
        }
        s.drho_dt[i] = @reduce(.Add, v_acc);
    }
}

/// Bender-Koschier Divergence-Free solver: enforces div(v) = 0 on compressed/interior fluid.
pub fn correctDivergenceError(s: *sph.SphState, dt: f32) struct { iters: u32, err: f32 } {
    const inv_dt = 1.0 / dt;
    const mass_dt: Vec4 = @splat(sph.MASS * dt);
    const max_iters: u32 = 8;
    const tol: f32 = 0.002 * sph.REST_DENS * inv_dt;

    // Warm-start from previous step's kappa_v
    for (0..sph.NUM_PARTICLES) |i| {
        if (s.dens[i] < 0.85 * sph.REST_DENS or s.nbr_cnt[i] < 6) {
            s.kappa_v[i] = 0.0;
        } else {
            s.kappa_v[i] *= 0.5;
        }
    }

    var it: u32 = 0;
    var mean_err: f32 = 0.0;
    while (it < max_iters) : (it += 1) {
        computeDensityDerivative(s);

        var err_sum: f32 = 0.0;
        var active: u32 = 0;
        for (0..sph.NUM_PARTICLES) |i| {
            // Only enforce divergence-free on compressed/interior particles (no artificial tensile sticking)
            const drho = if (s.dens[i] >= 0.92 * sph.REST_DENS and s.nbr_cnt[i] >= 6)
                @max(s.drho_dt[i], 0.0)
            else
                0.0;
            const kv = drho * s.alpha[i] * inv_dt;
            s.kappa_v[i] = kv;
            if (drho > 0.0) {
                err_sum += drho;
                active += 1;
            }
        }

        mean_err = if (active > 0) err_sum / @as(f32, @floatFromInt(active)) else 0.0;

        // Apply symmetric divergence pressure impulse
        for (0..sph.NUM_PARTICLES) |i| {
            const kvi_over_rho = s.kappa_v[i] / s.dens[i];
            const cnt: usize = s.nbr_cnt[i];
            const base = i * sph.MAX_NEIGHBORS;
            const v_ki: Vec4 = @splat(kvi_over_rho);

            var v_dvx: Vec4 = @splat(0.0);
            var v_dvy: Vec4 = @splat(0.0);

            var k: usize = 0;
            while (k < cnt) : (k += 4) {
                const j0 = s.nbr_idx[base + k];
                const j1 = s.nbr_idx[base + k + 1];
                const j2 = s.nbr_idx[base + k + 2];
                const j3 = s.nbr_idx[base + k + 3];

                const v_kj: Vec4 = .{
                    s.kappa_v[j0] / s.dens[j0],
                    s.kappa_v[j1] / s.dens[j1],
                    s.kappa_v[j2] / s.dens[j2],
                    s.kappa_v[j3] / s.dens[j3],
                };
                const k_sum = v_ki + v_kj;
                const gx: Vec4 = s.nbr_gx[base + k ..][0..4].*;
                const gy: Vec4 = s.nbr_gy[base + k ..][0..4].*;

                v_dvx -= mass_dt * k_sum * gx;
                v_dvy -= mass_dt * k_sum * gy;
            }
            s.vx[i] += @reduce(.Add, v_dvx);
            s.vy[i] += @reduce(.Add, v_dvy);
        }

        if (it >= 1 and mean_err < tol) break;
    }

    return .{ .iters = it + 1, .err = mean_err };
}

pub fn applyNonPressureForces(s: *sph.SphState, dt: f32) void {
    const mass_v: Vec4 = @splat(sph.MASS);
    const xsph_v: Vec4 = @splat(sph.VISC_XSPH);

    // XSPH velocity smoothing + gravity
    for (0..sph.NUM_PARTICLES) |i| {
        const cnt: usize = s.nbr_cnt[i];
        const base = i * sph.MAX_NEIGHBORS;
        const vxi: Vec4 = @splat(s.vx[i]);
        const vyi: Vec4 = @splat(s.vy[i]);

        var v_dvx: Vec4 = @splat(0.0);
        var v_dvy: Vec4 = @splat(0.0);

        var k: usize = 0;
        while (k < cnt) : (k += 4) {
            const j0 = s.nbr_idx[base + k];
            const j1 = s.nbr_idx[base + k + 1];
            const j2 = s.nbr_idx[base + k + 2];
            const j3 = s.nbr_idx[base + k + 3];

            const vxj: Vec4 = .{ s.vx[j0], s.vx[j1], s.vx[j2], s.vx[j3] };
            const vyj: Vec4 = .{ s.vy[j0], s.vy[j1], s.vy[j2], s.vy[j3] };
            const dj: Vec4 = .{ s.dens[j0], s.dens[j1], s.dens[j2], s.dens[j3] };
            const vw: Vec4 = s.nbr_w[base + k ..][0..4].*;

            const factor = xsph_v * (mass_v / dj) * vw;
            v_dvx += (vxj - vxi) * factor;
            v_dvy += (vyj - vyi) * factor;
        }

        s.vx[i] += @reduce(.Add, v_dvx);
        s.vy[i] += @reduce(.Add, v_dvy) + sph.GRAVITY_Y * dt;
    }
}

/// Bender-Koschier Constant-Density solver: enforces predicted density <= rho_0.
pub fn correctDensityError(s: *sph.SphState, dt: f32) struct { iters: u32, err: f32 } {
    const inv_dt2 = 1.0 / (dt * dt);
    const mass_dt: Vec4 = @splat(sph.MASS * dt);
    const max_iters: u32 = 12;
    const tol: f32 = 0.002 * sph.REST_DENS;

    @memset(s.kappa, 0.0);

    var it: u32 = 0;
    var mean_err: f32 = 0.0;
    while (it < max_iters) : (it += 1) {
        computeDensityDerivative(s);

        var err_sum: f32 = 0.0;
        var compressed: u32 = 0;
        for (0..sph.NUM_PARTICLES) |i| {
            const rho_star = s.dens[i] + dt * s.drho_dt[i];
            const err = @max(rho_star - sph.REST_DENS, 0.0);
            s.kappa[i] = err * s.alpha[i] * inv_dt2;
            if (err > 0.0) {
                err_sum += err;
                compressed += 1;
            }
        }

        mean_err = if (compressed > 0) err_sum / @as(f32, @floatFromInt(compressed)) else 0.0;

        for (0..sph.NUM_PARTICLES) |i| {
            const ki_over_rho = s.kappa[i] / s.dens[i];
            const cnt: usize = s.nbr_cnt[i];
            const base = i * sph.MAX_NEIGHBORS;
            const v_ki: Vec4 = @splat(ki_over_rho);

            var v_dvx: Vec4 = @splat(0.0);
            var v_dvy: Vec4 = @splat(0.0);

            var k: usize = 0;
            while (k < cnt) : (k += 4) {
                const j0 = s.nbr_idx[base + k];
                const j1 = s.nbr_idx[base + k + 1];
                const j2 = s.nbr_idx[base + k + 2];
                const j3 = s.nbr_idx[base + k + 3];

                const v_kj: Vec4 = .{
                    s.kappa[j0] / s.dens[j0],
                    s.kappa[j1] / s.dens[j1],
                    s.kappa[j2] / s.dens[j2],
                    s.kappa[j3] / s.dens[j3],
                };
                const k_sum = v_ki + v_kj;
                const gx: Vec4 = s.nbr_gx[base + k ..][0..4].*;
                const gy: Vec4 = s.nbr_gy[base + k ..][0..4].*;

                v_dvx -= mass_dt * k_sum * gx;
                v_dvy -= mass_dt * k_sum * gy;
            }
            s.vx[i] += @reduce(.Add, v_dvx);
            s.vy[i] += @reduce(.Add, v_dvy);
        }

        if (it >= 1 and mean_err < tol) break;
    }

    return .{ .iters = it + 1, .err = mean_err };
}

pub fn integrateAndCollide(s: *sph.SphState, dt: f32) void {
    const pad: f32 = 0.04;
    const min_x = pad;
    const max_x = sph.DOMAIN_W - pad;
    const min_y = pad;
    const max_y = sph.DOMAIN_H - pad;

    // Obstacle block in dam-break path: x in [1.75, 2.05], y in [0, 0.42]
    const obs_x0: f32 = 1.75;
    const obs_x1: f32 = 2.05;
    const obs_y1: f32 = 0.42;

    for (0..sph.NUM_PARTICLES) |i| {
        s.vx[i] = @min(@max(s.vx[i], -12.0), 12.0);
        s.vy[i] = @min(@max(s.vy[i], -12.0), 12.0);

        s.x[i] += s.vx[i] * dt;
        s.y[i] += s.vy[i] * dt;

        if (s.x[i] < min_x) {
            s.x[i] = min_x;
            if (s.vx[i] < 0.0) s.vx[i] = -0.3 * s.vx[i];
        } else if (s.x[i] > max_x) {
            s.x[i] = max_x;
            if (s.vx[i] > 0.0) s.vx[i] = -0.3 * s.vx[i];
        }

        if (s.y[i] < min_y) {
            s.y[i] = min_y;
            if (s.vy[i] < 0.0) s.vy[i] = -0.3 * s.vy[i];
        } else if (s.y[i] > max_y) {
            s.y[i] = max_y;
            if (s.vy[i] > 0.0) s.vy[i] = -0.3 * s.vy[i];
        }

        // Rigid step obstacle collision
        if (s.x[i] > obs_x0 and s.x[i] < obs_x1 and s.y[i] < obs_y1) {
            const d_left = s.x[i] - obs_x0;
            const d_right = obs_x1 - s.x[i];
            const d_top = obs_y1 - s.y[i];
            if (d_top <= d_left and d_top <= d_right) {
                s.y[i] = obs_y1;
                if (s.vy[i] < 0.0) s.vy[i] = -0.2 * s.vy[i];
            } else if (d_left <= d_right) {
                s.x[i] = obs_x0;
                if (s.vx[i] > 0.0) s.vx[i] = -0.2 * s.vx[i];
            } else {
                s.x[i] = obs_x1;
                if (s.vx[i] < 0.0) s.vx[i] = -0.2 * s.vx[i];
            }
        }
    }
}

pub fn stepDFSPH(s: *sph.SphState, dt: f32) SolveStats {
    applyNonPressureForces(s, dt);
    const dens_res = correctDensityError(s, dt);
    integrateAndCollide(s, dt);
    sph.buildNeighborhoods(s);
    sph.computeDensitiesAndAlpha(s);
    const div_res = correctDivergenceError(s, dt);
    return .{
        .div_iters = div_res.iters,
        .dens_iters = dens_res.iters,
        .mean_dens_err = dens_res.err,
        .mean_div_err = div_res.err,
    };
}
