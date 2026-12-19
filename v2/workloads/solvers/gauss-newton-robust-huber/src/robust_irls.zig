const std = @import("std");
const linalg = @import("linalg.zig");

pub const Estimator = enum {
    l2,
    huber,
    cauchy,
};

pub const SolveResult = struct {
    iters: usize,
    final_loss: f64,
    l2_rms: f64,
    converged: bool,
};

pub const EvalFn = *const fn (
    ctx: *const anyopaque,
    params: []const f64,
    res_out: []f64,
    jac_cols_out: ?[]f64,
) void;

pub const Workspace = struct {
    res: []f64,
    abs_res: []f64,
    weights: []f64,
    jac_cols: []f64,
    w_jac_cols: []f64,
    w_rhs: []f64,
    delta: []f64,
    trial_params: []f64,
    trial_res: []f64,

    pub fn init(alloc: std.mem.Allocator, max_m: usize, max_p: usize) !Workspace {
        return .{
            .res = try alloc.alloc(f64, max_m),
            .abs_res = try alloc.alloc(f64, max_m),
            .weights = try alloc.alloc(f64, max_m),
            .jac_cols = try alloc.alloc(f64, max_m * max_p),
            .w_jac_cols = try alloc.alloc(f64, max_m * max_p),
            .w_rhs = try alloc.alloc(f64, max_m),
            .delta = try alloc.alloc(f64, max_p),
            .trial_params = try alloc.alloc(f64, max_p),
            .trial_res = try alloc.alloc(f64, max_m),
        };
    }
};

fn computeMadScale(res: []const f64, scratch: []f64) f64 {
    for (res, 0..) |v, i| {
        scratch[i] = @abs(v);
    }
    std.sort.pdq(f64, scratch[0..res.len], {}, std.sort.asc(f64));
    const mid = res.len / 2;
    const med = if ((res.len & 1) == 1)
        scratch[mid]
    else
        0.5 * (scratch[mid - 1] + scratch[mid]);
    return @max(1.4826 * med, 1e-4);
}

fn computeWeightAndLoss(est: Estimator, r: f64, scale: f64) struct { w: f64, rho: f64 } {
    const u = r / scale;
    const au = @abs(u);
    switch (est) {
        .l2 => return .{ .w = 1.0, .rho = 0.5 * u * u },
        .huber => {
            const k: f64 = 1.345;
            if (au <= k) {
                return .{ .w = 1.0, .rho = 0.5 * u * u };
            } else {
                return .{ .w = k / au, .rho = k * (au - 0.5 * k) };
            }
        },
        .cauchy => {
            const c: f64 = 2.3849;
            const uc = u / c;
            const uc2 = uc * uc;
            return .{
                .w = 1.0 / (1.0 + uc2),
                .rho = 0.5 * c * c * @log(1.0 + uc2),
            };
        },
    }
}

fn totalLoss(est: Estimator, res: []const f64, scale: f64) f64 {
    var sum: f64 = 0.0;
    for (res) |r| {
        sum += computeWeightAndLoss(est, r, scale).rho;
    }
    return sum;
}

pub fn solveIRLS(
    ws: *Workspace,
    ctx: *const anyopaque,
    eval_fn: EvalFn,
    params: []f64,
    m: usize,
    est: Estimator,
    max_iters: usize,
) SolveResult {
    const p = params.len;
    const res = ws.res[0..m];
    const weights = ws.weights[0..m];
    const jac = ws.jac_cols[0 .. m * p];
    const w_jac = ws.w_jac_cols[0 .. m * p];
    const w_rhs = ws.w_rhs[0..m];
    const delta = ws.delta[0..p];
    const trial_p = ws.trial_params[0..p];
    const trial_r = ws.trial_res[0..m];

    var iter: usize = 0;
    var converged = false;
    var cur_loss: f64 = 0.0;
    var scale: f64 = 1.0;

    while (iter < max_iters) : (iter += 1) {
        eval_fn(ctx, params, res, jac);

        // Adaptive robust scale from MAD of residuals (kept >= 1e-4; freeze after early IRLS warm-up)
        if (iter == 0 or (iter < 6 and est != .l2)) {
            scale = computeMadScale(res, ws.abs_res[0..m]);
        }

        cur_loss = 0.0;
        for (0..m) |i| {
            const wr = computeWeightAndLoss(est, res[i], scale);
            weights[i] = wr.w;
            cur_loss += wr.rho;
            const sw = @sqrt(wr.w);
            w_rhs[i] = -sw * res[i];
        }

        // Build weighted Jacobian W^{1/2} * J using SIMD128
        for (0..p) |j| {
            const src_col = jac[j * m .. (j + 1) * m];
            const dst_col = w_jac[j * m .. (j + 1) * m];
            var i: usize = 0;
            while (i + 2 <= m) : (i += 2) {
                const w0 = @sqrt(weights[i]);
                const w1 = @sqrt(weights[i + 1]);
                const vw: linalg.F64x2 = .{ w0, w1 };
                const vj: linalg.F64x2 = src_col[i..][0..2].*;
                dst_col[i..][0..2].* = vw * vj;
            }
            while (i < m) : (i += 1) {
                dst_col[i] = @sqrt(weights[i]) * src_col[i];
            }
        }

        if (!linalg.solveHouseholderQR(w_jac, w_rhs, m, p, delta)) {
            break;
        }

        const step_norm = @sqrt(linalg.normSqSimd(delta));
        const param_norm = @sqrt(linalg.normSqSimd(params));
        if (step_norm < 1e-9 * (1.0 + param_norm)) {
            converged = true;
            break;
        }

        // Backtracking line search on M-estimator loss
        var alpha: f64 = 1.0;
        var accepted = false;
        for (0..10) |_| {
            for (0..p) |j| {
                trial_p[j] = params[j] + alpha * delta[j];
            }
            eval_fn(ctx, trial_p, trial_r, null);
            const t_loss = totalLoss(est, trial_r, scale);
            if (t_loss <= cur_loss + 1e-12) {
                @memcpy(params, trial_p);
                cur_loss = t_loss;
                accepted = true;
                break;
            }
            alpha *= 0.5;
        }

        if (!accepted) {
            // Take tiny damped step or terminate
            converged = true;
            break;
        }
    }

    eval_fn(ctx, params, res, null);
    const rms = @sqrt(linalg.normSqSimd(res) / @as(f64, @floatFromInt(m)));
    return .{
        .iters = iter,
        .final_loss = cur_loss,
        .l2_rms = rms,
        .converged = converged,
    };
}
