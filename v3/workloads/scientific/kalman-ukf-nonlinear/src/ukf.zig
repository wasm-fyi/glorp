const std = @import("std");
const math = std.math;
const la = @import("linalg.zig");

pub fn MerweWeights(comptime NX: usize) type {
    return struct {
        wm: [2 * NX + 1]f64,
        wc: [2 * NX + 1]f64,
        gamma: f64,

        pub fn init(alpha: f64, beta: f64, kappa: f64) @This() {
            const n_f: f64 = @floatFromInt(NX);
            const lambda = alpha * alpha * (n_f + kappa) - n_f;
            const scale = n_f + lambda;
            const gamma = @sqrt(scale);

            var res: @This() = undefined;
            res.gamma = gamma;
            res.wm[0] = lambda / scale;
            res.wc[0] = res.wm[0] + (1.0 - alpha * alpha + beta);
            const w_tail = 0.5 / scale;
            for (1..2 * NX + 1) |i| {
                res.wm[i] = w_tail;
                res.wc[i] = w_tail;
            }
            return res;
        }
    };
}

pub fn generateSigmaPoints(
    comptime NX: usize,
    x: [NX]f64,
    p: [NX][NX]f64,
    gamma: f64,
) [2 * NX + 1][NX]f64 {
    const l = la.cholesky(NX, p);
    var sigmas: [2 * NX + 1][NX]f64 = undefined;
    sigmas[0] = x;
    for (0..NX) |col| {
        for (0..NX) |row| {
            const offset = gamma * l[row][col];
            sigmas[1 + col][row] = x[row] + offset;
            sigmas[1 + NX + col][row] = x[row] - offset;
        }
    }
    return sigmas;
}

/// 5D CTRV (Coordinated Turn Rate & Velocity) state transition:
/// x = [px, py, v, yaw, yaw_rate]
pub fn ctrvProcess(x: [5]f64, dt: f64) [5]f64 {
    const px = x[0];
    const py = x[1];
    const v = x[2];
    const yaw = x[3];
    const yr = x[4];

    var nx = x;
    if (@abs(yr) > 1e-5) {
        const y_next = yaw + yr * dt;
        nx[0] = px + (v / yr) * (@sin(y_next) - @sin(yaw));
        nx[1] = py + (v / yr) * (-@cos(y_next) + @cos(yaw));
        nx[3] = la.wrapAngle(y_next);
    } else {
        nx[0] = px + v * @cos(yaw) * dt;
        nx[1] = py + v * @sin(yaw) * dt;
        nx[3] = la.wrapAngle(yaw + yr * dt);
    }
    return nx;
}

/// Dual-station nonlinear range-bearing observation:
/// Station A at (0, 0), Station B at (1100, -350).
pub fn dualRadarObserve(x: [5]f64) [4]f64 {
    const dx1 = x[0];
    const dy1 = x[1];
    const r1 = @sqrt(dx1 * dx1 + dy1 * dy1);
    const b1 = math.atan2(dy1, dx1);

    const dx2 = x[0] - 1100.0;
    const dy2 = x[1] + 350.0;
    const r2 = @sqrt(dx2 * dx2 + dy2 * dy2);
    const b2 = math.atan2(dy2, dx2);

    return .{ r1, b1, r2, b2 };
}

pub const CtrvUkf = struct {
    x: [5]f64,
    p: [5][5]f64,
    q_proc: [5][5]f64,
    r_meas: [4][4]f64,
    weights: MerweWeights(5),
    last_nis: f64,

    pub fn init(x0: [5]f64, p0: [5][5]f64, q_proc: [5][5]f64, r_meas: [4][4]f64) CtrvUkf {
        return .{
            .x = x0,
            .p = p0,
            .q_proc = q_proc,
            .r_meas = r_meas,
            .weights = MerweWeights(5).init(1.0, 2.0, 1.0),
            .last_nis = 0.0,
        };
    }

    pub fn step(self: *CtrvUkf, z: [4]f64, dt: f64) void {
        const NX = 5;
        const NZ = 4;
        const NS = 2 * NX + 1;

        const sigmas_in = generateSigmaPoints(NX, self.x, self.p, self.weights.gamma);
        var sigmas_pred: [NS][NX]f64 = undefined;
        for (0..NS) |i| {
            sigmas_pred[i] = ctrvProcess(sigmas_in[i], dt);
        }

        // Mean prediction (circular mean for heading yaw at index 3)
        var x_pred: [NX]f64 = std.mem.zeroes([NX]f64);
        var sin_sum: f64 = 0.0;
        var cos_sum: f64 = 0.0;
        for (0..NS) |i| {
            const w = self.weights.wm[i];
            x_pred[0] += w * sigmas_pred[i][0];
            x_pred[1] += w * sigmas_pred[i][1];
            x_pred[2] += w * sigmas_pred[i][2];
            sin_sum += w * @sin(sigmas_pred[i][3]);
            cos_sum += w * @cos(sigmas_pred[i][3]);
            x_pred[4] += w * sigmas_pred[i][4];
        }
        x_pred[3] = math.atan2(sin_sum, cos_sum);

        // Covariance prediction
        var p_pred = self.q_proc;
        for (0..NS) |i| {
            var dx: [NX]f64 = undefined;
            for (0..NX) |r| {
                dx[r] = sigmas_pred[i][r] - x_pred[r];
            }
            dx[3] = la.wrapAngle(dx[3]);
            const w = self.weights.wc[i];
            for (0..NX) |r| {
                for (0..NX) |c| {
                    p_pred[r][c] += w * dx[r] * dx[c];
                }
            }
        }
        la.symmetrize(NX, &p_pred);

        // Transform predicted sigma points through measurement model
        const sigmas_z_src = generateSigmaPoints(NX, x_pred, p_pred, self.weights.gamma);
        var z_sig: [NS][NZ]f64 = undefined;
        for (0..NS) |i| {
            z_sig[i] = dualRadarObserve(sigmas_z_src[i]);
        }

        var z_pred: [NZ]f64 = .{ 0.0, 0.0, 0.0, 0.0 };
        var sb1: f64 = 0.0;
        var cb1: f64 = 0.0;
        var sb2: f64 = 0.0;
        var cb2: f64 = 0.0;
        for (0..NS) |i| {
            const w = self.weights.wm[i];
            z_pred[0] += w * z_sig[i][0];
            sb1 += w * @sin(z_sig[i][1]);
            cb1 += w * @cos(z_sig[i][1]);
            z_pred[2] += w * z_sig[i][2];
            sb2 += w * @sin(z_sig[i][3]);
            cb2 += w * @cos(z_sig[i][3]);
        }
        z_pred[1] = math.atan2(sb1, cb1);
        z_pred[3] = math.atan2(sb2, cb2);

        var p_zz = self.r_meas;
        var p_xz: [NX][NZ]f64 = std.mem.zeroes([NX][NZ]f64);

        for (0..NS) |i| {
            var dx: [NX]f64 = undefined;
            for (0..NX) |r| dx[r] = sigmas_z_src[i][r] - x_pred[r];
            dx[3] = la.wrapAngle(dx[3]);

            const dz: [NZ]f64 = .{
                z_sig[i][0] - z_pred[0],
                la.wrapAngle(z_sig[i][1] - z_pred[1]),
                z_sig[i][2] - z_pred[2],
                la.wrapAngle(z_sig[i][3] - z_pred[3]),
            };

            const w = self.weights.wc[i];
            for (0..NZ) |r| {
                for (0..NZ) |c| p_zz[r][c] += w * dz[r] * dz[c];
            }
            for (0..NX) |r| {
                for (0..NZ) |c| p_xz[r][c] += w * dx[r] * dz[c];
            }
        }
        la.symmetrize(NZ, &p_zz);

        const k_gain = la.solveRightSpd(NX, NZ, p_xz, p_zz);
        const innov: [NZ]f64 = .{
            z[0] - z_pred[0],
            la.wrapAngle(z[1] - z_pred[1]),
            z[2] - z_pred[2],
            la.wrapAngle(z[3] - z_pred[3]),
        };

        const l_zz = la.cholesky(NZ, p_zz);
        const inv_innov = la.cholSolveVec(NZ, l_zz, innov);
        var nis: f64 = 0.0;
        for (0..NZ) |i| nis += innov[i] * inv_innov[i];
        self.last_nis = nis;

        for (0..NX) |r| {
            var corr: f64 = 0.0;
            for (0..NZ) |c| corr += k_gain[r][c] * innov[c];
            x_pred[r] += corr;
        }
        x_pred[3] = la.wrapAngle(x_pred[3]);
        self.x = x_pred;

        var p_new = p_pred;
        for (0..NX) |r| {
            for (0..NX) |c| {
                var sub: f64 = 0.0;
                for (0..NZ) |a| {
                    var kp: f64 = 0.0;
                    for (0..NZ) |b| kp += k_gain[r][b] * p_zz[b][a];
                    sub += kp * k_gain[c][a];
                }
                p_new[r][c] -= sub;
            }
        }
        la.symmetrize(NX, &p_new);
        self.p = p_new;
    }
};

/// 6D 3D-Ballistic / Aerodynamic Drag Target UKF:
/// x = [px, py, pz, vx, vy, vz], z = [range, azimuth, elevation]
pub fn ballisticProcess(x: [6]f64, dt: f64) [6]f64 {
    const kd = 0.0018;
    const g = 9.80665;
    const v_vec: @Vector(4, f64) = .{ x[3], x[4], x[5], 0.0 };
    const v2_vec = v_vec * v_vec;
    const speed = @sqrt(v2_vec[0] + v2_vec[1] + v2_vec[2]);

    const ax = -kd * speed * x[3];
    const ay = -kd * speed * x[4];
    const az = -kd * speed * x[5] - g;

    const half_dt2 = 0.5 * dt * dt;
    return .{
        x[0] + x[3] * dt + ax * half_dt2,
        x[1] + x[4] * dt + ay * half_dt2,
        x[2] + x[5] * dt + az * half_dt2,
        x[3] + ax * dt,
        x[4] + ay * dt,
        x[5] + az * dt,
    };
}

pub fn radar3dObserve(x: [6]f64) [3]f64 {
    const rho_xy = @sqrt(x[0] * x[0] + x[1] * x[1]);
    const r = @sqrt(rho_xy * rho_xy + x[2] * x[2]);
    const az = math.atan2(x[1], x[0]);
    const el = math.atan2(x[2], @max(rho_xy, 1e-6));
    return .{ r, az, el };
}

pub const BallisticUkf = struct {
    x: [6]f64,
    p: [6][6]f64,
    q_proc: [6][6]f64,
    r_meas: [3][3]f64,
    weights: MerweWeights(6),
    last_nis: f64,

    pub fn init(x0: [6]f64, p0: [6][6]f64, q_proc: [6][6]f64, r_meas: [3][3]f64) BallisticUkf {
        return .{
            .x = x0,
            .p = p0,
            .q_proc = q_proc,
            .r_meas = r_meas,
            .weights = MerweWeights(6).init(1.0, 2.0, 1.0),
            .last_nis = 0.0,
        };
    }

    pub fn step(self: *BallisticUkf, z: [3]f64, dt: f64) void {
        const NX = 6;
        const NZ = 3;
        const NS = 2 * NX + 1;

        const sigmas_in = generateSigmaPoints(NX, self.x, self.p, self.weights.gamma);
        var sigmas_pred: [NS][NX]f64 = undefined;
        for (0..NS) |i| sigmas_pred[i] = ballisticProcess(sigmas_in[i], dt);

        var x_pred: [NX]f64 = std.mem.zeroes([NX]f64);
        for (0..NS) |i| {
            const w = self.weights.wm[i];
            for (0..NX) |r| x_pred[r] += w * sigmas_pred[i][r];
        }

        var p_pred = self.q_proc;
        for (0..NS) |i| {
            const w = self.weights.wc[i];
            for (0..NX) |r| {
                const dr = sigmas_pred[i][r] - x_pred[r];
                for (0..NX) |c| p_pred[r][c] += w * dr * (sigmas_pred[i][c] - x_pred[c]);
            }
        }
        la.symmetrize(NX, &p_pred);

        const sigmas_z_src = generateSigmaPoints(NX, x_pred, p_pred, self.weights.gamma);
        var z_sig: [NS][NZ]f64 = undefined;
        for (0..NS) |i| z_sig[i] = radar3dObserve(sigmas_z_src[i]);

        var z_pred: [NZ]f64 = .{ 0.0, 0.0, 0.0 };
        var saz: f64 = 0.0;
        var caz: f64 = 0.0;
        for (0..NS) |i| {
            const w = self.weights.wm[i];
            z_pred[0] += w * z_sig[i][0];
            saz += w * @sin(z_sig[i][1]);
            caz += w * @cos(z_sig[i][1]);
            z_pred[2] += w * z_sig[i][2];
        }
        z_pred[1] = math.atan2(saz, caz);

        var p_zz = self.r_meas;
        var p_xz: [NX][NZ]f64 = std.mem.zeroes([NX][NZ]f64);
        for (0..NS) |i| {
            const dz: [NZ]f64 = .{
                z_sig[i][0] - z_pred[0],
                la.wrapAngle(z_sig[i][1] - z_pred[1]),
                la.wrapAngle(z_sig[i][2] - z_pred[2]),
            };
            const w = self.weights.wc[i];
            for (0..NZ) |r| {
                for (0..NZ) |c| p_zz[r][c] += w * dz[r] * dz[c];
            }
            for (0..NX) |r| {
                const dxr = sigmas_z_src[i][r] - x_pred[r];
                for (0..NZ) |c| p_xz[r][c] += w * dxr * dz[c];
            }
        }
        la.symmetrize(NZ, &p_zz);

        const k_gain = la.solveRightSpd(NX, NZ, p_xz, p_zz);
        const innov: [NZ]f64 = .{
            z[0] - z_pred[0],
            la.wrapAngle(z[1] - z_pred[1]),
            la.wrapAngle(z[2] - z_pred[2]),
        };

        const l_zz = la.cholesky(NZ, p_zz);
        const inv_innov = la.cholSolveVec(NZ, l_zz, innov);
        var nis: f64 = 0.0;
        for (0..NZ) |i| nis += innov[i] * inv_innov[i];
        self.last_nis = nis;

        for (0..NX) |r| {
            var corr: f64 = 0.0;
            for (0..NZ) |c| corr += k_gain[r][c] * innov[c];
            x_pred[r] += corr;
        }
        self.x = x_pred;

        var p_new = p_pred;
        for (0..NX) |r| {
            for (0..NX) |c| {
                var sub: f64 = 0.0;
                for (0..NZ) |a| {
                    var kp: f64 = 0.0;
                    for (0..NZ) |b| kp += k_gain[r][b] * p_zz[b][a];
                    sub += kp * k_gain[c][a];
                }
                p_new[r][c] -= sub;
            }
        }
        la.symmetrize(NX, &p_new);
        self.p = p_new;
    }
};
