const std = @import("std");
const qr = @import("qr_simd.zig");
const dyn = @import("dynamics.zig");
const ckf = @import("ckf.zig");

var g_ckf: ckf.CkfFilter = undefined;

inline fn mix64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 1099511628211;
    x ^= x >> 33;
    return x;
}

inline fn quantMix(h: u64, v: f64, scale: f64) u64 {
    const q: i64 = @intFromFloat(@round(v * scale));
    return mix64(h, @bitCast(q));
}

const DeterministicRng = struct {
    state: u64,

    fn nextU64(self: *DeterministicRng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    fn nextUniform(self: *DeterministicRng) f64 {
        const u = (self.nextU64() >> 11) | 1;
        return @as(f64, @floatFromInt(u)) / 9007199254740992.0;
    }

    fn nextNormal(self: *DeterministicRng) f64 {
        const uni1 = self.nextUniform();
        const uni2 = self.nextUniform();
        return @sqrt(-2.0 * @log(uni1)) * @cos(2.0 * std.math.pi * uni2);
    }
};

/// Verify Householder Tria(A) identity S*S^T == A*A^T and 3rd-degree cubature rule exactness.
fn verifyCkfInvariants() !void {
    // 1. Test Tria(A) on a 6x10 dense matrix
    var a: [6 * 10]f64 = undefined;
    var rng = DeterministicRng{ .state = 0x123456789ABCDEF0 };
    for (0..6 * 10) |i| {
        a[i] = rng.nextNormal();
    }
    var s: [6 * 6]f64 = undefined;
    var work: [qr.MAX_COLS * qr.MAX_ROWS]f64 = undefined;
    qr.triaHouseholder(&a, 6, 10, &s, &work);

    for (0..6) |r| {
        if (s[r * 6 + r] <= 1e-9) return error.QrNonPositiveDiag;
        for (r + 1..6) |c| {
            if (@abs(s[r * 6 + c]) > 1e-12) return error.QrNotLowerTri;
        }
        for (0..6) |c| {
            var ss: f64 = 0.0;
            for (0..6) |k| ss += s[r * 6 + k] * s[c * 6 + k];
            var aa: f64 = 0.0;
            for (0..10) |k| aa += a[r * 10 + k] * a[c * 10 + k];
            if (@abs(ss - aa) > 1e-10) return error.QrGramMismatch;
        }
    }

    // 2. Verify 3rd-degree spherical-radial cubature rule exactness for quadratic form g(x) = sum((i+1)*x_i^2)
    const x0 = [ckf.N]f64{ 1.0, -2.0, 0.5, 3.0, -1.5, 0.8, 0.2, -0.1, 0.05, 0.4, -0.3, 0.2 };
    const p0 = [ckf.N]f64{ 4.0, 3.5, 2.5, 1.8, 1.4, 1.2, 0.5, 0.4, 0.6, 0.3, 0.2, 0.25 };
    const q0 = [ckf.N]f64{ 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.01, 0.01, 0.01, 0.01, 0.01, 0.01 };
    const r0 = [ckf.M]f64{ 0.5, 0.01, 0.01, 0.1, 0.5, 0.01, 0.01, 0.1 };
    g_ckf.init(x0, p0, q0, r0);
    // Inject off-diagonal correlations into S so P = S*S^T is non-diagonal
    for (1..ckf.N) |r| {
        g_ckf.s[r * ckf.N + (r - 1)] = 0.35;
    }
    g_ckf.generateCubaturePoints(&g_ckf.x);

    var cub_mean: f64 = 0.0;
    for (0..ckf.NUM_PTS) |pt| {
        var g_val: f64 = 0.0;
        for (0..ckf.N) |j| {
            g_val += @as(f64, @floatFromInt(j + 1)) * g_ckf.cub_x[pt][j] * g_ckf.cub_x[pt][j];
        }
        cub_mean += g_val;
    }
    cub_mean /= @as(f64, @floatFromInt(ckf.NUM_PTS));

    // Analytical E[sum (j+1) x_j^2] = sum (j+1) * (mu_j^2 + P_{jj})
    var exact_mean: f64 = 0.0;
    for (0..ckf.N) |j| {
        var p_jj: f64 = 0.0;
        for (0..ckf.N) |k| {
            p_jj += g_ckf.s[j * ckf.N + k] * g_ckf.s[j * ckf.N + k];
        }
        exact_mean += @as(f64, @floatFromInt(j + 1)) * (x0[j] * x0[j] + p_jj);
    }
    if (@abs(cub_mean - exact_mean) > 1e-9) return error.CubatureExpectationFailed;
}

export fn benchmark() u64 {
    verifyCkfInvariants() catch return 0xDEAD0001;

    var x_true = [ckf.N]f64{
        12.0, 8.0, 22.0,   // pos (m)
        11.5, 4.2, 1.8,    // vel (m/s)
        0.06, -0.04, 0.24, // angular turn rate (rad/s)
        0.18, -0.12, 0.09, // acceleration bias (m/s^2)
    };

    // Perturbed initial filter estimate
    const x_init = [ckf.N]f64{
        16.5, 4.5, 25.0,
        9.0, 6.0, 0.5,
        0.0, 0.0, 0.10,
        0.0, 0.0, 0.0,
    };
    const p0_diag = [ckf.N]f64{ 25.0, 25.0, 16.0, 9.0, 9.0, 6.0, 0.2, 0.2, 0.2, 0.5, 0.5, 0.5 };
    const q_diag = [ckf.N]f64{ 0.01, 0.01, 0.01, 0.04, 0.04, 0.04, 0.002, 0.002, 0.003, 0.002, 0.002, 0.002 };
    const r_diag = [ckf.M]f64{ 0.16, 0.000025, 0.000025, 0.04, 0.16, 0.000025, 0.000025, 0.04 };

    g_ckf.init(x_init, p0_diag, q_diag, r_diag);

    var rng = DeterministicRng{ .state = 0xCAFEBABE20261218 };
    const dt: f64 = 0.05; // 20 Hz radar updates over 180 steps (9.0 s)
    var digest: u64 = 14695981039346656037;
    var err_sq_sum: f64 = 0.0;

    for (0..180) |step| {
        // True nonlinear maneuver + smooth turn excitation
        x_true = dyn.processModel(&x_true, dt);
        const t = @as(f64, @floatFromInt(step)) * dt;
        x_true[8] += 0.015 * @sin(t * 0.9);
        x_true[6] += 0.008 * @cos(t * 0.6);

        // Noisy dual-station radar measurement
        var z_meas = dyn.measurementModel(&x_true);
        for (0..ckf.M) |j| {
            z_meas[j] += @sqrt(r_diag[j]) * rng.nextNormal();
        }

        g_ckf.predict(dt);
        g_ckf.update(&z_meas);

        // Verify square-root diagonal stays strictly positive
        for (0..ckf.N) |i| {
            if (g_ckf.s[i * ckf.N + i] <= 0.0) return 0xDEAD0002;
        }

        if (step >= 40) {
            const dx = g_ckf.x[0] - x_true[0];
            const dy = g_ckf.x[1] - x_true[1];
            const dz = g_ckf.x[2] - x_true[2];
            err_sq_sum += dx * dx + dy * dy + dz * dz;
        }

        if ((step & 3) == 0) {
            for (0..6) |i| {
                digest = quantMix(digest, g_ckf.x[i], 100000.0);
            }
            digest = quantMix(digest, g_ckf.covTrace(), 100000.0);
        }
    }

    const pos_rmse = @sqrt(err_sq_sum / 140.0);
    if (pos_rmse > 0.6) return 0xDEAD0003;

    digest = quantMix(digest, pos_rmse, 1000000.0);
    return digest;
}
