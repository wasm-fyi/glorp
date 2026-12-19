const std = @import("std");
const mat = @import("matrix.zig");
const erc = @import("erc.zig");

var g_heap_buf: [512 * 1024]u8 = undefined;

fn quantize64(v: f64) i64 {
    const scaled = v * 1e9;
    return @intFromFloat(@round(std.math.clamp(scaled, -9e17, 9e17)));
}

fn verifyDiagonalAnalytical(alloc: std.mem.Allocator) !bool {
    // Diagonal covariance Sigma = diag(0.04, 0.09, 0.16, 0.25) -> vols [0.2, 0.3, 0.4, 0.5]
    // Exact ERC solution has w_i proportional to 1 / sigma_i = [5, 10/3, 2.5, 2]
    const n: usize = 4;
    var cov = try mat.SymMatrix.init(alloc, n);
    const vars = [4]f64{ 0.04, 0.09, 0.16, 0.25 };
    for (0..n) |i| cov.set(i, i, vars[i]);

    const budgets = [4]f64{ 0.25, 0.25, 0.25, 0.25 };
    const res = try erc.solveErcCcd(alloc, cov, &budgets, 1e-12, 200);
    if (!res.converged or res.max_rc_error > 1e-11) return false;

    const inv_vols = [4]f64{ 1.0 / 0.2, 1.0 / 0.3, 1.0 / 0.4, 1.0 / 0.5 };
    const sum_iv = inv_vols[0] + inv_vols[1] + inv_vols[2] + inv_vols[3];
    for (0..n) |i| {
        const expected_w = inv_vols[i] / sum_iv;
        if (@abs(res.weights[i] - expected_w) > 1e-9) return false;
    }
    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    const ok_diag = verifyDiagonalAnalytical(alloc) catch return 0xDEAD_0001;
    if (!ok_diag) return 0xDEAD_0002;

    const Scenarios = struct {
        n: usize,
        seed: u64,
        crisis_mult: f64,
        corr_shock: f64,
        budget_mode: u8,
    };

    const suite = [_]Scenarios{
        .{ .n = 12, .seed = 0x1001_2002_3003_4001, .crisis_mult = 1.00, .corr_shock = 0.00, .budget_mode = 0 },
        .{ .n = 16, .seed = 0x1001_2002_3003_4002, .crisis_mult = 1.45, .corr_shock = 0.35, .budget_mode = 0 },
        .{ .n = 24, .seed = 0x1001_2002_3003_4003, .crisis_mult = 1.15, .corr_shock = 0.10, .budget_mode = 1 },
        .{ .n = 32, .seed = 0x1001_2002_3003_4004, .crisis_mult = 1.75, .corr_shock = 0.55, .budget_mode = 2 },
        .{ .n = 24, .seed = 0x1001_2002_3003_4005, .crisis_mult = 0.85, .corr_shock = -0.10, .budget_mode = 0 },
    };

    var hasher = std.hash.XxHash64.init(0x9E37_79B9_7F4A_7C15);

    for (suite, 0..) |sc, idx| {
        fba.reset();
        const cov = mat.buildFactorCovariance(alloc, sc.n, sc.seed, sc.crisis_mult, sc.corr_shock) catch return 0xDEAD_0010 + idx;
        const budgets = alloc.alloc(f64, sc.n) catch return 0xDEAD_0020 + idx;

        var bsum: f64 = 0.0;
        for (0..sc.n) |i| {
            budgets[i] = switch (sc.budget_mode) {
                0 => 1.0, // pure Equal Risk Contribution
                1 => if (i % 5 == 0) 1.8 else if (i % 5 == 1) 1.2 else 0.8, // tilted sleeve budget
                else => 1.0 + 0.15 * @as(f64, @floatFromInt(i % 4)),
            };
            bsum += budgets[i];
        }
        for (0..sc.n) |i| budgets[i] /= bsum;

        const res = erc.solveErcCcd(alloc, cov, budgets, 1e-11, 500) catch return 0xDEAD_0030 + idx;
        if (!res.converged or res.max_rc_error > 1e-9) {
            return 0xDEAD_0040 + idx;
        }

        const naive_err = erc.naiveInvVolError(alloc, cov, budgets) catch return 0xDEAD_0050 + idx;
        if (res.max_rc_error >= naive_err) {
            return 0xDEAD_0060 + idx;
        }

        const pv_q = quantize64(res.port_vol);
        const dr_q = quantize64(res.div_ratio);
        const ne_q = quantize64(naive_err);
        hasher.update(std.mem.asBytes(&pv_q));
        hasher.update(std.mem.asBytes(&dr_q));
        hasher.update(std.mem.asBytes(&ne_q));
        hasher.update(std.mem.asBytes(&res.iterations));

        for (0..sc.n) |i| {
            const wq = quantize64(res.weights[i]);
            const rcq = quantize64(res.risk_contrib[i]);
            const mrq = quantize64(res.marginal_risk[i]);
            hasher.update(std.mem.asBytes(&wq));
            hasher.update(std.mem.asBytes(&rcq));
            hasher.update(std.mem.asBytes(&mrq));
        }
    }

    return hasher.final();
}
