const std = @import("std");
const csc = @import("csc.zig");
const admm = @import("admm.zig");

pub const ProblemBuilder = struct {
    n: usize,
    m: usize,
    p_p: [csc.MAX_N + 1]usize = undefined,
    p_i: [csc.MAX_P_NNZ]usize = undefined,
    p_x: [csc.MAX_P_NNZ]f64 = undefined,
    p_nnz: usize = 0,

    a_p: [csc.MAX_N + 1]usize = undefined,
    a_i: [csc.MAX_A_NNZ]usize = undefined,
    a_x: [csc.MAX_A_NNZ]f64 = undefined,
    a_nnz: usize = 0,

    q: [csc.MAX_N]f64 = @splat(0.0),
    l: [csc.MAX_M]f64 = @splat(-1e20),
    u: [csc.MAX_M]f64 = @splat(1e20),

    fn begin(n: usize, m: usize) ProblemBuilder {
        var b = ProblemBuilder{ .n = n, .m = m };
        b.p_p[0] = 0;
        b.a_p[0] = 0;
        return b;
    }

    fn pushP(self: *ProblemBuilder, row: usize, val: f64) void {
        self.p_i[self.p_nnz] = row;
        self.p_x[self.p_nnz] = val;
        self.p_nnz += 1;
    }

    fn endPCol(self: *ProblemBuilder, col: usize) void {
        self.p_p[col + 1] = self.p_nnz;
    }

    fn pushA(self: *ProblemBuilder, row: usize, val: f64) void {
        self.a_i[self.a_nnz] = row;
        self.a_x[self.a_nnz] = val;
        self.a_nnz += 1;
    }

    fn endACol(self: *ProblemBuilder, col: usize) void {
        self.a_p[col + 1] = self.a_nnz;
    }
};

fn buildSelfcheck(pb: *ProblemBuilder) void {
    // min 0.5*(2 x0^2 + x1^2) - 4 x0 - 2 x1
    // s.t. x0 + x1 <= 2, x0 >= 0, x1 >= 0
    // Exact optimal: x0 = 4/3, x1 = 2/3, obj = -14/3 = -4.6666666667
    pb.* = ProblemBuilder.begin(2, 3);
    pb.q[0] = -4.0;
    pb.q[1] = -2.0;

    pb.pushP(0, 2.0);
    pb.endPCol(0);
    pb.pushP(1, 1.0);
    pb.endPCol(1);

    pb.pushA(0, 1.0);
    pb.pushA(1, 1.0);
    pb.endACol(0);

    pb.pushA(0, 1.0);
    pb.pushA(2, 1.0);
    pb.endACol(1);

    pb.l[0] = -1e20;
    pb.u[0] = 2.0;
    pb.l[1] = 0.0;
    pb.u[1] = 1e20;
    pb.l[2] = 0.0;
    pb.u[2] = 1e20;
}

fn buildPortfolioQp(pb: *ProblemBuilder, n: usize, seed: u64) void {
    // Markowitz portfolio: min 0.5 * x^T P x - mu^T x
    // P is diagonal-dominant banded SPD covariance; sum x = 1, 0 <= x_i <= 0.25
    const m = 1 + n;
    pb.* = ProblemBuilder.begin(n, m);
    var rng = std.Random.SplitMix64.init(seed);

    for (0..n) |col| {
        const ret = 0.04 + 0.14 * @as(f64, @floatFromInt(rng.next() % 100)) / 100.0;
        pb.q[col] = -ret;

        // Upper-triangular entries of banded SPD covariance
        if (col >= 2) {
            const c2 = 0.02 + 0.02 * @as(f64, @floatFromInt(rng.next() % 50)) / 50.0;
            pb.pushP(col - 2, c2);
        }
        if (col >= 1) {
            const c1 = -0.04 + 0.08 * @as(f64, @floatFromInt(rng.next() % 100)) / 100.0;
            pb.pushP(col - 1, c1);
        }
        const diag = 0.35 + 0.40 * @as(f64, @floatFromInt(rng.next() % 100)) / 100.0;
        pb.pushP(col, diag);
        pb.endPCol(col);

        // Constraints: row 0 is sum x = 1, row (1 + col) is 0 <= x_col <= 0.25
        pb.pushA(0, 1.0);
        pb.pushA(1 + col, 1.0);
        pb.endACol(col);
    }

    pb.l[0] = 1.0;
    pb.u[0] = 1.0;
    for (0..n) |i| {
        pb.l[1 + i] = 0.0;
        pb.u[1 + i] = 0.25;
    }
}

fn buildMpcTrackingQp(pb: *ProblemBuilder, horizon: usize) void {
    // 2-state, 1-input double-integrator MPC over `horizon` steps
    // Vars per step: x0, x1, u -> n = 3 * horizon
    // Constraints: dynamics eq (2 * horizon) + box bounds on u and x0 (2 * horizon)
    const n = 3 * horizon;
    const m = 4 * horizon;
    pb.* = ProblemBuilder.begin(n, m);

    const dt: f64 = 0.2;
    const x_ref: f64 = 1.0;

    // Dynamics rows: 0..2*horizon-1
    // Step k state: x_k = (x0_k, x1_k), input u_k
    // x0_{k} - x0_{k-1} - dt * x1_{k-1} = 0
    // x1_{k} - 0.98 * x1_{k-1} - dt * u_k = 0
    // Wait: column-by-column build requires sorted row indices per column!
    for (0..horizon) |k| {
        const c_x0 = 3 * k;
        const c_x1 = 3 * k + 1;
        const c_u = 3 * k + 2;

        // Objective: 2*(x0 - x_ref)^2 + 0.5*x1^2 + 0.1*u^2
        pb.pushP(c_x0, 4.0);
        pb.endPCol(c_x0);
        pb.q[c_x0] = -4.0 * x_ref;

        pb.pushP(c_x1, 1.0);
        pb.endPCol(c_x1);
        pb.q[c_x1] = 0.0;

        pb.pushP(c_u, 0.2);
        pb.endPCol(c_u);
        pb.q[c_u] = 0.0;

        // A col c_x0:
        pb.pushA(2 * k, 1.0);
        if (k + 1 < horizon) pb.pushA(2 * (k + 1), -1.0);
        pb.pushA(2 * horizon + 2 * k, 1.0);
        pb.endACol(c_x0);

        // A col c_x1:
        pb.pushA(2 * k + 1, 1.0);
        if (k + 1 < horizon) {
            pb.pushA(2 * (k + 1), -dt);
            pb.pushA(2 * (k + 1) + 1, -0.98);
        }
        pb.endACol(c_x1);

        // A col c_u:
        pb.pushA(2 * k + 1, -dt);
        pb.pushA(2 * horizon + 2 * k + 1, 1.0);
        pb.endACol(c_u);
    }

    // Initial state x_{-1} = (0.0, 0.0) except initial offset on k=0: x0_0 = 0.1
    for (0..2 * horizon) |r| {
        pb.l[r] = 0.0;
        pb.u[r] = 0.0;
    }
    pb.l[0] = 0.1;
    pb.u[0] = 0.1;

    // Box bounds on x0 in [-1.5, 1.5], u in [-1.2, 1.2]
    for (0..horizon) |k| {
        pb.l[2 * horizon + 2 * k] = -1.5;
        pb.u[2 * horizon + 2 * k] = 1.5;
        pb.l[2 * horizon + 2 * k + 1] = -1.2;
        pb.u[2 * horizon + 2 * k + 1] = 1.2;
    }
}

fn buildRandomSpdQp(pb: *ProblemBuilder, n: usize, m: usize, seed: u64) void {
    // Strictly convex banded SPD QP with dense-ish inequality constraints l <= Ax <= u
    pb.* = ProblemBuilder.begin(n, m);
    var rng = std.Random.SplitMix64.init(seed);

    for (0..n) |col| {
        pb.q[col] = -2.0 + 4.0 * @as(f64, @floatFromInt(rng.next() % 1000)) / 1000.0;
        if (col >= 1) {
            pb.pushP(col - 1, -0.25);
        }
        pb.pushP(col, 2.5 + 0.5 * @as(f64, @floatFromInt(rng.next() % 100)) / 100.0);
        pb.endPCol(col);

        // Box row `col` (if col < m) + 3 coupled rows
        var rows: [4]usize = undefined;
        var vals: [4]f64 = undefined;
        var cnt: usize = 0;

        for (0..4) |t| {
            const r = (col * 3 + t * 7) % m;
            var dup = false;
            for (0..cnt) |prev| {
                if (rows[prev] == r) dup = true;
            }
            if (!dup) {
                rows[cnt] = r;
                vals[cnt] = if (t == 0) 1.0 else (-0.5 + @as(f64, @floatFromInt(rng.next() % 1000)) / 1000.0);
                cnt += 1;
            }
        }
        // Insertion sort row indices ascending
        for (1..cnt) |a| {
            const kr = rows[a];
            const kv = vals[a];
            var b = a;
            while (b > 0 and rows[b - 1] > kr) {
                rows[b] = rows[b - 1];
                vals[b] = vals[b - 1];
                b -= 1;
            }
            rows[b] = kr;
            vals[b] = kv;
        }
        for (0..cnt) |idx| pb.pushA(rows[idx], vals[idx]);
        pb.endACol(col);
    }

    for (0..m) |r| {
        pb.l[r] = -1.0 - 0.5 * @as(f64, @floatFromInt(r % 3));
        pb.u[r] = 1.5 + 0.5 * @as(f64, @floatFromInt(r % 4));
    }
}

fn solveBuilder(ws: *admm.OsqpWorkspace, pb: *ProblemBuilder, max_iters: u32, res: *admm.OsqpResult) void {
    const P = csc.CscMatrix{
        .m = pb.n,
        .n = pb.n,
        .p = pb.p_p[0 .. pb.n + 1],
        .i = pb.p_i[0..pb.p_nnz],
        .x = pb.p_x[0..pb.p_nnz],
    };
    const A = csc.CscMatrix{
        .m = pb.m,
        .n = pb.n,
        .p = pb.a_p[0 .. pb.n + 1],
        .i = pb.a_i[0..pb.a_nnz],
        .x = pb.a_x[0..pb.a_nnz],
    };
    admm.solveQp(ws, pb.n, pb.m, &P, pb.q[0..pb.n], &A, pb.l[0..pb.m], pb.u[0..pb.m], max_iters, 1e-4, 1e-4, res);
}

fn roundU64(v: f64) u64 {
    const iv: i64 = @intFromFloat(@round(v));
    return @bitCast(iv);
}

pub fn runSuite(ws: *admm.OsqpWorkspace, pb: *ProblemBuilder, res: *admm.OsqpResult) u64 {
    var words: [48]u64 = undefined;
    var w: usize = 0;

    // 1. Self-check: known optimal obj = -14/3 = -4.666667
    buildSelfcheck(pb);
    solveBuilder(ws, pb, 1500, res);
    if (!res.converged or @abs(res.obj_val + (14.0 / 3.0)) > 1e-3) {
        return 0xDEAD0001;
    }
    words[w] = roundU64(res.obj_val * 1e6) ^ res.iters;
    w += 1;

    // 2. Markowitz Portfolio QP (n=24, m=25)
    buildPortfolioQp(pb, 24, 0x51A7F00D12345678);
    solveBuilder(ws, pb, 2000, res);
    if (res.prim_res > 1e-2 or res.dual_res > 1e-2) {
        return 0xDEAD0002;
    }
    words[w] = roundU64(res.obj_val * 1e6) ^ (@as(u64, res.iters) << 16) ^ res.rho_updates;
    w += 1;
    for (0..4) |k| {
        words[w] = roundU64(res.x[k * 5] * 1e6);
        w += 1;
    }

    // 3. Double-Integrator MPC Tracking QP (horizon=18 -> n=54, m=72)
    buildMpcTrackingQp(pb, 18);
    solveBuilder(ws, pb, 2500, res);
    if (res.prim_res > 1e-2 or res.dual_res > 1e-2) {
        return 0xDEAD0003;
    }
    words[w] = roundU64(res.obj_val * 1e6) ^ (@as(u64, res.iters) << 16) ^ res.rho_updates;
    w += 1;
    for (0..6) |k| {
        words[w] = roundU64(res.x[k * 8] * 1e6);
        w += 1;
    }

    // 4. Banded SPD Inequality QP (n=48, m=48)
    buildRandomSpdQp(pb, 48, 48, 0xABCDEF0123456789);
    solveBuilder(ws, pb, 2000, res);
    if (res.prim_res > 1e-2 or res.dual_res > 1e-2) {
        return 0xDEAD0004;
    }
    words[w] = roundU64(res.obj_val * 1e6) ^ (@as(u64, res.iters) << 16);
    w += 1;
    for (0..6) |k| {
        words[w] = roundU64(res.x[k * 7] * 1e6);
        w += 1;
    }

    return std.hash.XxHash64.hash(0x05CA123456789ABC, std.mem.sliceAsBytes(words[0..w]));
}
