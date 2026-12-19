const std = @import("std");
const qr = @import("qr_simd.zig");
const dyn = @import("dynamics.zig");
const F64x2 = qr.F64x2;

pub const N = dyn.STATE_DIM;     // 12
pub const M = dyn.MEAS_DIM;      // 8
pub const NUM_PTS = 2 * N;       // 24
pub const JOINT_DIM = M + N;     // 20
pub const JOINT_COLS = NUM_PTS + M; // 32

pub const CkfFilter = struct {
    x: [N]f64,
    s: [N * N]f64,      // Lower-triangular square-root covariance (P = S * S^T)
    s_q: [N * N]f64,    // Process noise square-root factor
    s_r: [M * M]f64,    // Measurement noise square-root factor

    // Preallocated cubature & QR workspace (zero dynamic allocation)
    cub_x: [NUM_PTS][N]f64,
    prop_x: [NUM_PTS][N]f64,
    prop_z: [NUM_PTS][M]f64,
    x_pred: [N]f64,
    z_pred: [M]f64,
    a_pred: [N * (NUM_PTS + N)]f64,
    m_joint: [JOINT_DIM * JOINT_COLS]f64,
    s_joint: [JOINT_DIM * JOINT_DIM]f64,
    gain_k: [N * M]f64,
    qr_work: [qr.MAX_COLS * qr.MAX_ROWS]f64,

    pub fn init(self: *CkfFilter, x0: [N]f64, p0_diag: [N]f64, q_diag: [N]f64, r_diag: [M]f64) void {
        self.x = x0;
        @memset(&self.s, 0.0);
        @memset(&self.s_q, 0.0);
        @memset(&self.s_r, 0.0);
        for (0..N) |i| {
            self.s[i * N + i] = @sqrt(p0_diag[i]);
            self.s_q[i * N + i] = @sqrt(q_diag[i]);
        }
        for (0..M) |i| {
            self.s_r[i * M + i] = @sqrt(r_diag[i]);
        }
    }

    pub fn generateCubaturePoints(self: *CkfFilter, center: *const [N]f64) void {
        const sqrt_n = @sqrt(@as(f64, @floatFromInt(N)));
        const sn_vec: F64x2 = @splat(sqrt_n);

        for (0..N) |col| {
            // Point col: center + sqrt(n) * S[:, col]
            // Point col + N: center - sqrt(n) * S[:, col]
            var row: usize = 0;
            while (row + 1 < N) : (row += 2) {
                const c2: F64x2 = .{ center[row], center[row + 1] };
                const s2: F64x2 = .{ self.s[row * N + col], self.s[(row + 1) * N + col] };
                const delta = sn_vec * s2;
                const plus = c2 + delta;
                const minus = c2 - delta;
                self.cub_x[col][row] = plus[0];
                self.cub_x[col][row + 1] = plus[1];
                self.cub_x[col + N][row] = minus[0];
                self.cub_x[col + N][row + 1] = minus[1];
            }
        }
    }

    pub fn predict(self: *CkfFilter, dt: f64) void {
        const inv_2n: f64 = 1.0 / @as(f64, @floatFromInt(NUM_PTS));
        const inv_sqrt_2n: f64 = @sqrt(inv_2n);

        self.generateCubaturePoints(&self.x);

        @memset(&self.x_pred, 0.0);
        for (0..NUM_PTS) |i| {
            self.prop_x[i] = dyn.processModel(&self.cub_x[i], dt);
            for (0..N) |r| {
                self.x_pred[r] += self.prop_x[i][r];
            }
        }
        for (0..N) |r| {
            self.x_pred[r] *= inv_2n;
        }

        // Form A_pred = [ X_dev (N x 2N), S_Q (N x N) ]
        const a_cols = NUM_PTS + N;
        for (0..N) |r| {
            const row_off = r * a_cols;
            for (0..NUM_PTS) |i| {
                self.a_pred[row_off + i] = inv_sqrt_2n * (self.prop_x[i][r] - self.x_pred[r]);
            }
            for (0..N) |j| {
                self.a_pred[row_off + NUM_PTS + j] = self.s_q[r * N + j];
            }
        }

        qr.triaHouseholder(&self.a_pred, N, a_cols, &self.s, &self.qr_work);
        self.x = self.x_pred;
    }

    pub fn update(self: *CkfFilter, z_meas: *const [M]f64) void {
        const inv_2n: f64 = 1.0 / @as(f64, @floatFromInt(NUM_PTS));
        const inv_sqrt_2n: f64 = @sqrt(inv_2n);

        self.generateCubaturePoints(&self.x);

        for (0..NUM_PTS) |i| {
            self.prop_z[i] = dyn.measurementModel(&self.cub_x[i]);
        }

        // Compute predicted measurement mean (using circular mean for azimuth angles at indices 1, 5)
        for (0..M) |r| {
            if (r == 1 or r == 5) {
                var sum_sin: f64 = 0.0;
                var sum_cos: f64 = 0.0;
                for (0..NUM_PTS) |i| {
                    sum_sin += @sin(self.prop_z[i][r]);
                    sum_cos += @cos(self.prop_z[i][r]);
                }
                self.z_pred[r] = std.math.atan2(sum_sin, sum_cos);
            } else {
                var sum: f64 = 0.0;
                for (0..NUM_PTS) |i| {
                    sum += self.prop_z[i][r];
                }
                self.z_pred[r] = sum * inv_2n;
            }
        }

        // Build M_joint = [ Z_dev, S_R ; X_dev, 0 ] of size (M + N) x (2N + M)
        @memset(&self.m_joint, 0.0);
        for (0..M) |r| {
            const row_off = r * JOINT_COLS;
            for (0..NUM_PTS) |i| {
                var diff = self.prop_z[i][r] - self.z_pred[r];
                if (r == 1 or r == 5 or r == 2 or r == 6) {
                    diff = dyn.wrapAngle(diff);
                }
                self.m_joint[row_off + i] = inv_sqrt_2n * diff;
            }
            for (0..M) |j| {
                self.m_joint[row_off + NUM_PTS + j] = self.s_r[r * M + j];
            }
        }

        for (0..N) |r| {
            const row_off = (M + r) * JOINT_COLS;
            for (0..NUM_PTS) |i| {
                self.m_joint[row_off + i] = inv_sqrt_2n * (self.cub_x[i][r] - self.x[r]);
            }
        }

        qr.triaHouseholder(&self.m_joint, JOINT_DIM, JOINT_COLS, &self.s_joint, &self.qr_work);

        // Extract Kalman gain K = S_21 * S_11^{-1}
        qr.solveGainFromSubblocks(&self.s_joint, JOINT_DIM, M, N, &self.gain_k);

        // Extract updated square-root covariance S_{k|k} = S_22 (bottom-right N x N block)
        for (0..N) |r| {
            const src_row = (M + r) * JOINT_DIM + M;
            const dst_row = r * N;
            for (0..N) |c| {
                self.s[dst_row + c] = self.s_joint[src_row + c];
            }
        }

        // Innovation & state update: x = x_pred + K * (z_meas - z_pred)
        var innov: [M]f64 = undefined;
        for (0..M) |j| {
            var d = z_meas[j] - self.z_pred[j];
            if (j == 1 or j == 5 or j == 2 or j == 6) {
                d = dyn.wrapAngle(d);
            }
            innov[j] = d;
        }

        for (0..N) |r| {
            var corr: f64 = 0.0;
            const k_row = r * M;
            for (0..M) |j| {
                corr += self.gain_k[k_row + j] * innov[j];
            }
            self.x[r] += corr;
        }
    }

    pub fn covTrace(self: *const CkfFilter) f64 {
        // tr(P) = ||S||_F^2
        var tr: f64 = 0.0;
        for (self.s) |v| {
            tr += v * v;
        }
        return tr;
    }
};
