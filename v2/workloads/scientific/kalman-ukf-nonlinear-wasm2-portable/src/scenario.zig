const std = @import("std");
const math = std.math;
const ukf = @import("ukf.zig");
const la = @import("linalg.zig");

pub const Rng = struct {
    state: u64,

    pub fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn nextF64(self: *Rng) f64 {
        return @as(f64, @floatFromInt(self.nextU64() >> 11)) * (1.0 / 9007199254740992.0);
    }

    pub fn nextNormal(self: *Rng) f64 {
        const ua = @max(self.nextF64(), 1e-12);
        const ub = self.nextF64();
        return @sqrt(-2.0 * @log(ua)) * @cos(2.0 * math.pi * ub);
    }
};

pub const ScenarioStats = struct {
    rmse_ukf: f64,
    rmse_raw: f64,
    mean_nis: f64,
    hash_acc: u64,
};

fn mix64(h: u64, x: u64) u64 {
    var z = h ^ x;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn quantize(v: f64, scale: f64) u64 {
    if (!math.isFinite(v)) return 0;
    const i: i64 = @intFromFloat(@round(v * scale));
    return @bitCast(i);
}

/// Tail-recursive CTRV tracking loop using Wasm 3.0 tail-call (`return_call`).
fn runCtrvStepTail(
    filter: *ukf.CtrvUkf,
    truth: *[5]f64,
    rng: *Rng,
    step_idx: usize,
    total_steps: usize,
    dt: f64,
    err_ukf_sq: f64,
    err_raw_sq: f64,
    nis_sum: f64,
    hash_acc: u64,
    out: *ScenarioStats,
) void {
    if (step_idx >= total_steps) {
        const n_f: f64 = @floatFromInt(total_steps);
        out.* = .{
            .rmse_ukf = @sqrt(err_ukf_sq / n_f),
            .rmse_raw = @sqrt(err_raw_sq / n_f),
            .mean_nis = nis_sum / n_f,
            .hash_acc = hash_acc,
        };
        return;
    }

    // Time-varying turn rate maneuver
    if (step_idx == 45) truth[4] = 0.14;
    if (step_idx == 95) truth[4] = -0.18;
    if (step_idx == 145) truth[4] = 0.04;
    truth.* = ukf.ctrvProcess(truth.*, dt);
    truth[2] += 0.05 * rng.nextNormal();
    truth[4] += 0.004 * rng.nextNormal();

    const z_clean = ukf.dualRadarObserve(truth.*);
    const z_noisy: [4]f64 = .{
        z_clean[0] + 6.5 * rng.nextNormal(),
        la.wrapAngle(z_clean[1] + 0.018 * rng.nextNormal()),
        z_clean[2] + 6.5 * rng.nextNormal(),
        la.wrapAngle(z_clean[3] + 0.018 * rng.nextNormal()),
    };

    filter.step(z_noisy, dt);

    const dx_u = filter.x[0] - truth[0];
    const dy_u = filter.x[1] - truth[1];
    const raw_px = z_noisy[0] * @cos(z_noisy[1]);
    const raw_py = z_noisy[0] * @sin(z_noisy[1]);
    const dx_r = raw_px - truth[0];
    const dy_r = raw_py - truth[1];

    var h = mix64(hash_acc, quantize(filter.x[0], 100.0));
    h = mix64(h, quantize(filter.x[1], 100.0));
    h = mix64(h, quantize(filter.x[3], 1000.0));

    return @call(.always_tail, runCtrvStepTail, .{
        filter,
        truth,
        rng,
        step_idx + 1,
        total_steps,
        dt,
        err_ukf_sq + dx_u * dx_u + dy_u * dy_u,
        err_raw_sq + dx_r * dx_r + dy_r * dy_r,
        nis_sum + filter.last_nis,
        h,
        out,
    });
}

pub fn runCtrvScenario(seed: u64, turn_init: f64) ScenarioStats {
    var rng = Rng{ .state = seed };
    var truth: [5]f64 = .{ 420.0, 180.0, 28.0, 0.35, turn_init };

    var p0 = std.mem.zeroes([5][5]f64);
    p0[0][0] = 25.0;
    p0[1][1] = 25.0;
    p0[2][2] = 4.0;
    p0[3][3] = 0.05;
    p0[4][4] = 0.01;

    var q_proc = std.mem.zeroes([5][5]f64);
    q_proc[0][0] = 0.08;
    q_proc[1][1] = 0.08;
    q_proc[2][2] = 0.15;
    q_proc[3][3] = 0.002;
    q_proc[4][4] = 0.002;

    var r_meas = std.mem.zeroes([4][4]f64);
    r_meas[0][0] = 6.5 * 6.5;
    r_meas[1][1] = 0.018 * 0.018;
    r_meas[2][2] = 6.5 * 6.5;
    r_meas[3][3] = 0.018 * 0.018;

    const x0: [5]f64 = .{ truth[0] + 5.0, truth[1] - 4.0, truth[2] - 1.5, truth[3] + 0.08, turn_init };
    var filter = ukf.CtrvUkf.init(x0, p0, q_proc, r_meas);

    var stats: ScenarioStats = undefined;
    runCtrvStepTail(&filter, &truth, &rng, 0, 180, 0.25, 0.0, 0.0, 0.0, seed, &stats);
    return stats;
}

pub fn runBallisticScenario(seed: u64) ScenarioStats {
    var rng = Rng{ .state = seed };
    var truth: [6]f64 = .{ 300.0, -150.0, 60.0, 85.0, 42.0, 130.0 };

    var p0 = std.mem.zeroes([6][6]f64);
    p0[0][0] = 36.0;
    p0[1][1] = 36.0;
    p0[2][2] = 36.0;
    p0[3][3] = 9.0;
    p0[4][4] = 9.0;
    p0[5][5] = 9.0;

    var q_proc = std.mem.zeroes([6][6]f64);
    q_proc[0][0] = 0.2;
    q_proc[1][1] = 0.2;
    q_proc[2][2] = 0.2;
    q_proc[3][3] = 0.5;
    q_proc[4][4] = 0.5;
    q_proc[5][5] = 0.5;

    var r_meas = std.mem.zeroes([3][3]f64);
    r_meas[0][0] = 9.0 * 9.0;
    r_meas[1][1] = 0.015 * 0.015;
    r_meas[2][2] = 0.015 * 0.015;

    const x0: [6]f64 = .{
        truth[0] + 6.0,
        truth[1] - 6.0,
        truth[2] + 4.0,
        truth[3] - 2.0,
        truth[4] + 2.0,
        truth[5] - 2.5,
    };
    var filter = ukf.BallisticUkf.init(x0, p0, q_proc, r_meas);

    const steps: usize = 160;
    const dt: f64 = 0.12;
    var err_ukf_sq: f64 = 0.0;
    var err_raw_sq: f64 = 0.0;
    var nis_sum: f64 = 0.0;
    var h = seed;

    for (0..steps) |_| {
        truth = ukf.ballisticProcess(truth, dt);
        const z_clean = ukf.radar3dObserve(truth);
        const z_noisy: [3]f64 = .{
            z_clean[0] + 9.0 * rng.nextNormal(),
            la.wrapAngle(z_clean[1] + 0.015 * rng.nextNormal()),
            la.wrapAngle(z_clean[2] + 0.015 * rng.nextNormal()),
        };

        filter.step(z_noisy, dt);

        const dx = filter.x[0] - truth[0];
        const dy = filter.x[1] - truth[1];
        const dz = filter.x[2] - truth[2];
        err_ukf_sq += dx * dx + dy * dy + dz * dz;

        const r_xy = z_noisy[0] * @cos(z_noisy[2]);
        const rx = r_xy * @cos(z_noisy[1]) - truth[0];
        const ry = r_xy * @sin(z_noisy[1]) - truth[1];
        const rz = z_noisy[0] * @sin(z_noisy[2]) - truth[2];
        err_raw_sq += rx * rx + ry * ry + rz * rz;
        nis_sum += filter.last_nis;

        h = mix64(h, quantize(filter.x[0], 100.0));
        h = mix64(h, quantize(filter.x[2], 100.0));
    }

    const n_f: f64 = @floatFromInt(steps);
    return .{
        .rmse_ukf = @sqrt(err_ukf_sq / n_f),
        .rmse_raw = @sqrt(err_raw_sq / n_f),
        .mean_nis = nis_sum / n_f,
        .hash_acc = h,
    };
}
