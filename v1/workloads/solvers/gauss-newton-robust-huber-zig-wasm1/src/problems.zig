const std = @import("std");

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUniform(state: *u64) f64 {
    const u = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(u)) * (1.0 / 9007199254740992.0);
}

fn randNormal(state: *u64) f64 {
    // Irwin-Hall / CLT sum of 6 uniforms -> approx N(0, 1)
    var sum: f64 = 0.0;
    for (0..6) |_| {
        sum += randUniform(state) - 0.5;
    }
    return sum * 1.4142135623730951;
}

/// Problem 1: 2D Camera Extrinsic + Scale + Radial Lens Distortion (6 params, 2*N residuals)
/// params = [tx, ty, theta, log_scale, k1, k2]
pub const CameraProblem = struct {
    n_pts: usize,
    src_x: [80]f64,
    src_y: [80]f64,
    obs_x: [80]f64,
    obs_y: [80]f64,
    true_params: [6]f64,

    pub fn init(seed: u64) CameraProblem {
        var rng = seed;
        var prob: CameraProblem = undefined;
        prob.n_pts = 80;
        prob.true_params = .{ 0.42, -0.31, 0.38, 0.14, -0.18, 0.07 };

        const tx = prob.true_params[0];
        const ty = prob.true_params[1];
        const c = @cos(prob.true_params[2]);
        const s = @sin(prob.true_params[2]);
        const sc = @exp(prob.true_params[3]);
        const k1 = prob.true_params[4];
        const k2 = prob.true_params[5];

        for (0..prob.n_pts) |i| {
            const x = (randUniform(&rng) - 0.5) * 1.6;
            const y = (randUniform(&rng) - 0.5) * 1.6;
            prob.src_x[i] = x;
            prob.src_y[i] = y;

            const r2 = x * x + y * y;
            const rad = 1.0 + k1 * r2 + k2 * r2 * r2;
            const dx = x * rad;
            const dy = y * rad;
            var ox = sc * (c * dx - s * dy) + tx + 0.002 * randNormal(&rng);
            var oy = sc * (s * dx + c * dy) + ty + 0.002 * randNormal(&rng);

            // Inject 18% gross correspondence mismatches
            if ((i % 11) == 3 or (i % 13) == 7) {
                ox += (randUniform(&rng) - 0.5) * 2.8;
                oy += (randUniform(&rng) - 0.5) * 2.8;
            }
            prob.obs_x[i] = ox;
            prob.obs_y[i] = oy;
        }
        return prob;
    }

    pub fn eval(
        ctx: *const anyopaque,
        params: []const f64,
        res_out: []f64,
        jac_cols_out: ?[]f64,
    ) void {
        const self: *const CameraProblem = @ptrCast(@alignCast(ctx));
        const m = self.n_pts * 2;
        const tx = params[0];
        const ty = params[1];
        const theta = params[2];
        const ls = params[3];
        const k1 = params[4];
        const k2 = params[5];

        const c = @cos(theta);
        const s = @sin(theta);
        const sc = @exp(ls);

        for (0..self.n_pts) |i| {
            const x = self.src_x[i];
            const y = self.src_y[i];
            const r2 = x * x + y * y;
            const r4 = r2 * r2;
            const rad = 1.0 + k1 * r2 + k2 * r4;
            const dx = x * rad;
            const dy = y * rad;

            const rx = c * dx - s * dy;
            const ry = s * dx + c * dy;
            const px = sc * rx + tx;
            const py = sc * ry + ty;

            const row0 = 2 * i;
            const row1 = row0 + 1;
            res_out[row0] = px - self.obs_x[i];
            res_out[row1] = py - self.obs_y[i];

            if (jac_cols_out) |jac| {
                // col 0: d/dtx
                jac[0 * m + row0] = 1.0;
                jac[0 * m + row1] = 0.0;
                // col 1: d/dty
                jac[1 * m + row0] = 0.0;
                jac[1 * m + row1] = 1.0;
                // col 2: d/dtheta
                jac[2 * m + row0] = sc * (-s * dx - c * dy);
                jac[2 * m + row1] = sc * (c * dx - s * dy);
                // col 3: d/d(log_scale)
                jac[3 * m + row0] = sc * rx;
                jac[3 * m + row1] = sc * ry;
                // col 4: d/dk1
                const rx_u = c * x - s * y;
                const ry_u = s * x + c * y;
                jac[4 * m + row0] = sc * r2 * rx_u;
                jac[4 * m + row1] = sc * r2 * ry_u;
                // col 5: d/dk2
                jac[5 * m + row0] = sc * r4 * rx_u;
                jac[5 * m + row1] = sc * r4 * ry_u;
            }
        }
    }
};

/// Problem 2: 3D Range/Multilateration Localization with clock bias (4 params, 48 anchors)
/// params = [x, y, z, bias]
pub const RangeProblem = struct {
    n_anchors: usize,
    ax: [48]f64,
    ay: [48]f64,
    az: [48]f64,
    ranges: [48]f64,
    true_params: [4]f64,

    pub fn init(seed: u64) RangeProblem {
        var rng = seed;
        var prob: RangeProblem = undefined;
        prob.n_anchors = 48;
        prob.true_params = .{ 3.25, -1.85, 2.40, 0.75 };

        for (0..prob.n_anchors) |i| {
            const ang = @as(f64, @floatFromInt(i)) * 0.39;
            const ax = 10.0 * @cos(ang) + (randUniform(&rng) - 0.5) * 2.0;
            const ay = 10.0 * @sin(ang) + (randUniform(&rng) - 0.5) * 2.0;
            const az = 2.0 + 4.0 * @sin(ang * 0.5) + (randUniform(&rng) - 0.5);
            prob.ax[i] = ax;
            prob.ay[i] = ay;
            prob.az[i] = az;

            const dx = prob.true_params[0] - ax;
            const dy = prob.true_params[1] - ay;
            const dz = prob.true_params[2] - az;
            var d = @sqrt(dx * dx + dy * dy + dz * dz) + prob.true_params[3] + 0.01 * randNormal(&rng);

            // Inject 18% NLOS positive multipath outliers
            if ((i % 6) == 2) {
                d += 3.5 + 4.0 * randUniform(&rng);
            }
            prob.ranges[i] = d;
        }
        return prob;
    }

    pub fn eval(
        ctx: *const anyopaque,
        params: []const f64,
        res_out: []f64,
        jac_cols_out: ?[]f64,
    ) void {
        const self: *const RangeProblem = @ptrCast(@alignCast(ctx));
        const m = self.n_anchors;
        for (0..m) |i| {
            const dx = params[0] - self.ax[i];
            const dy = params[1] - self.ay[i];
            const dz = params[2] - self.az[i];
            const dist = @max(@sqrt(dx * dx + dy * dy + dz * dz), 1e-9);
            res_out[i] = dist + params[3] - self.ranges[i];
            if (jac_cols_out) |jac| {
                jac[0 * m + i] = dx / dist;
                jac[1 * m + i] = dy / dist;
                jac[2 * m + i] = dz / dist;
                jac[3 * m + i] = 1.0;
            }
        }
    }
};

/// Problem 3: Dual-Exponential Sensor Response Curve Fit (5 params, 64 samples)
/// model(t) = a0 + a1 * exp(-k1 * t) + a2 * exp(-k2 * t)
pub const DecayProblem = struct {
    n_samples: usize,
    t: [64]f64,
    y: [64]f64,
    true_params: [5]f64,

    pub fn init(seed: u64) DecayProblem {
        var rng = seed;
        var prob: DecayProblem = undefined;
        prob.n_samples = 64;
        prob.true_params = .{ 0.25, 2.40, 1.35, 1.15, 0.28 };
        for (0..prob.n_samples) |i| {
            const ti = @as(f64, @floatFromInt(i)) * 0.12;
            prob.t[i] = ti;
            var yi = prob.true_params[0] +
                prob.true_params[1] * @exp(-prob.true_params[2] * ti) +
                prob.true_params[3] * @exp(-prob.true_params[4] * ti) +
                0.005 * randNormal(&rng);
            if ((i % 7) == 4) {
                yi += (randUniform(&rng) - 0.3) * 2.2;
            }
            prob.y[i] = yi;
        }
        return prob;
    }

    pub fn eval(
        ctx: *const anyopaque,
        params: []const f64,
        res_out: []f64,
        jac_cols_out: ?[]f64,
    ) void {
        const self: *const DecayProblem = @ptrCast(@alignCast(ctx));
        const m = self.n_samples;
        for (0..m) |i| {
            const ti = self.t[i];
            const e1 = @exp(-params[2] * ti);
            const e2 = @exp(-params[4] * ti);
            const pred = params[0] + params[1] * e1 + params[3] * e2;
            res_out[i] = pred - self.y[i];
            if (jac_cols_out) |jac| {
                jac[0 * m + i] = 1.0;
                jac[1 * m + i] = e1;
                jac[2 * m + i] = -params[1] * ti * e1;
                jac[3 * m + i] = e2;
                jac[4 * m + i] = -params[3] * ti * e2;
            }
        }
    }
};
