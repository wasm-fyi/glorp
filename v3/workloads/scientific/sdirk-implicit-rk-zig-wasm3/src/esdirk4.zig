const std = @import("std");

/// Hairer & Wanner 5-stage, 4th-order A/L-stable stiffly-accurate SDIRK4(3)5L
/// with shared diagonal gamma = 1/4 and embedded 3rd-order error estimator.
pub const STAGES: usize = 5;
pub const GAMMA: f64 = 0.25;

pub const A_TABLEAU = [STAGES][STAGES]f64{
    .{ 0.25, 0.0, 0.0, 0.0, 0.0 },
    .{ 0.5, 0.25, 0.0, 0.0, 0.0 },
    .{ 17.0 / 50.0, -1.0 / 25.0, 0.25, 0.0, 0.0 },
    .{ 371.0 / 1360.0, -137.0 / 2720.0, 15.0 / 544.0, 0.25, 0.0 },
    .{ 25.0 / 24.0, -49.0 / 48.0, 125.0 / 16.0, -85.0 / 12.0, 0.25 },
};

pub const C_NODES = [STAGES]f64{ 0.25, 0.75, 0.55, 0.5, 1.0 };

/// 4th-order stiffly accurate weights (equal to row 4 of A)
pub const B4 = [STAGES]f64{
    25.0 / 24.0,
    -49.0 / 48.0,
    125.0 / 16.0,
    -85.0 / 12.0,
    0.25,
};

/// Embedded 3rd-order weights for adaptive error estimation
pub const B3 = [STAGES]f64{
    59.0 / 48.0,
    -17.0 / 96.0,
    225.0 / 32.0,
    -85.0 / 12.0,
    0.0,
};

pub const Stats = struct {
    accepted_steps: u32 = 0,
    rejected_steps: u32 = 0,
    lu_factorizations: u32 = 0,
    newton_solves: u32 = 0,
    rhs_evals: u32 = 0,
};

pub const Workspace = struct {
    dim: usize,
    jac: []f64,       // dim * dim
    lu_mat: []f64,    // dim * dim: shared-diagonal (I - h * gamma * J) LU factors
    piv: []usize,     // dim
    stages: [STAGES][]f64, // 5-stage derivative buffer k_i
    y_stage: []f64,   // dim
    y_base: []f64,    // dim
    rhs_tmp: []f64,   // dim
    res: []f64,       // dim
    delta: []f64,     // dim
    y_cand: []f64,    // dim
    y_err: []f64,     // dim

    pub fn init(alloc: std.mem.Allocator, dim: usize) !Workspace {
        var ws: Workspace = undefined;
        ws.dim = dim;
        ws.jac = try alloc.alloc(f64, dim * dim);
        ws.lu_mat = try alloc.alloc(f64, dim * dim);
        ws.piv = try alloc.alloc(usize, dim);
        for (0..STAGES) |s| {
            ws.stages[s] = try alloc.alloc(f64, dim);
        }
        ws.y_stage = try alloc.alloc(f64, dim);
        ws.y_base = try alloc.alloc(f64, dim);
        ws.rhs_tmp = try alloc.alloc(f64, dim);
        ws.res = try alloc.alloc(f64, dim);
        ws.delta = try alloc.alloc(f64, dim);
        ws.y_cand = try alloc.alloc(f64, dim);
        ws.y_err = try alloc.alloc(f64, dim);
        return ws;
    }
};

fn luFactor(mat: []f64, piv: []usize, n: usize) bool {
    for (0..n) |i| piv[i] = i;

    for (0..n) |k| {
        var max_row = k;
        var max_val = @abs(mat[k * n + k]);
        for ((k + 1)..n) |i| {
            const v = @abs(mat[i * n + k]);
            if (v > max_val) {
                max_val = v;
                max_row = i;
            }
        }
        if (max_val < 1.0e-15) return false;

        if (max_row != k) {
            const tmp_p = piv[k];
            piv[k] = piv[max_row];
            piv[max_row] = tmp_p;
            for (0..n) |j| {
                const tmp = mat[k * n + j];
                mat[k * n + j] = mat[max_row * n + j];
                mat[max_row * n + j] = tmp;
            }
        }

        const inv_diag = 1.0 / mat[k * n + k];
        for ((k + 1)..n) |i| {
            const factor = mat[i * n + k] * inv_diag;
            mat[i * n + k] = factor;
            for ((k + 1)..n) |j| {
                mat[i * n + j] -= factor * mat[k * n + j];
            }
        }
    }
    return true;
}

fn luSolve(lu: []const f64, piv: []const usize, b: []const f64, x: []f64, n: usize) void {
    for (0..n) |i| {
        x[i] = b[piv[i]];
    }
    for (0..n) |i| {
        var sum = x[i];
        for (0..i) |j| {
            sum -= lu[i * n + j] * x[j];
        }
        x[i] = sum;
    }
    var idx: usize = n;
    while (idx > 0) {
        idx -= 1;
        var sum = x[idx];
        for ((idx + 1)..n) |j| {
            sum -= lu[idx * n + j] * x[j];
        }
        x[idx] = sum / lu[idx * n + idx];
    }
}

pub fn integrate(
    comptime Ctx: type,
    ctx: Ctx,
    evalRhs: fn (f64, []const f64, []f64, Ctx) void,
    evalJac: fn (f64, []const f64, []f64, usize, Ctx) void,
    ws: *Workspace,
    y: []f64,
    t_start: f64,
    t_end: f64,
    h_init: f64,
    rtol: f64,
    atol: f64,
) Stats {
    const n = ws.dim;
    var stats = Stats{};
    var t = t_start;
    var h = @min(h_init, t_end - t_start);
    var need_new_jac = true;
    var last_jac_h: f64 = -1.0;

    while (t < t_end - 1.0e-14) {
        if (t + h > t_end) {
            h = t_end - t;
        }

        if (need_new_jac) {
            evalJac(t, y, ws.jac, n, ctx);
            need_new_jac = false;
            last_jac_h = -1.0;
        }

        // Rebuild shared-diagonal Newton matrix M = I - h * gamma * J once per step/h
        if (@abs(h - last_jac_h) > 1.0e-12 * @max(h, 1.0)) {
            const hg = h * GAMMA;
            for (0..n) |i| {
                for (0..n) |j| {
                    const ident: f64 = if (i == j) 1.0 else 0.0;
                    ws.lu_mat[i * n + j] = ident - hg * ws.jac[i * n + j];
                }
            }
            if (!luFactor(ws.lu_mat, ws.piv, n)) {
                h *= 0.5;
                need_new_jac = true;
                continue;
            }
            stats.lu_factorizations += 1;
            last_jac_h = h;
        }

        // Solve all 5 implicit stages reusing the SAME LU factorization
        var newton_failed = false;
        for (0..STAGES) |s| {
            const ts = t + C_NODES[s] * h;
            for (0..n) |i| {
                var acc = y[i];
                for (0..s) |j| {
                    acc += h * A_TABLEAU[s][j] * ws.stages[j][i];
                }
                ws.y_base[i] = acc;
            }

            // Initial guess for stage derivative k_s
            if (s == 0) {
                evalRhs(ts, y, ws.stages[0], ctx);
                stats.rhs_evals += 1;
            } else {
                @memcpy(ws.stages[s], ws.stages[s - 1]);
            }

            const h_gamma = h * GAMMA;
            const newton_tol = 0.05 * rtol;
            var converged = false;

            for (0..8) |_| {
                for (0..n) |i| {
                    ws.y_stage[i] = ws.y_base[i] + h_gamma * ws.stages[s][i];
                }
                evalRhs(ts, ws.y_stage, ws.rhs_tmp, ctx);
                stats.rhs_evals += 1;

                for (0..n) |i| {
                    ws.res[i] = ws.rhs_tmp[i] - ws.stages[s][i];
                }

                // Solve (I - h*gamma*J) * delta = res
                luSolve(ws.lu_mat, ws.piv, ws.res, ws.delta, n);
                stats.newton_solves += 1;

                var err_norm: f64 = 0.0;
                for (0..n) |i| {
                    ws.stages[s][i] += ws.delta[i];
                    const sc = atol + rtol * @max(@abs(ws.y_stage[i]), 1.0);
                    const r = ws.delta[i] / sc;
                    err_norm += r * r;
                }
                err_norm = @sqrt(err_norm / @as(f64, @floatFromInt(n)));
                if (err_norm <= newton_tol) {
                    converged = true;
                    break;
                }
            }

            if (!converged) {
                newton_failed = true;
                break;
            }
        }

        if (newton_failed) {
            stats.rejected_steps += 1;
            h *= 0.5;
            need_new_jac = true;
            continue;
        }

        // Stiffly accurate 4th-order solution & embedded 3rd-order error estimate
        var err_sq: f64 = 0.0;
        for (0..n) |i| {
            var sum4 = y[i];
            var sum3 = y[i];
            for (0..STAGES) |s| {
                sum4 += h * B4[s] * ws.stages[s][i];
                sum3 += h * B3[s] * ws.stages[s][i];
            }
            ws.y_cand[i] = sum4;
            const diff = sum4 - sum3;
            const sc = atol + rtol * @max(@abs(y[i]), @abs(sum4));
            const ratio = diff / sc;
            err_sq += ratio * ratio;
        }
        const err = @sqrt(err_sq / @as(f64, @floatFromInt(n)));

        if (err <= 1.0 or h <= 1.0e-7) {
            @memcpy(y, ws.y_cand);
            t += h;
            stats.accepted_steps += 1;
            need_new_jac = true;

            const safe_err = @max(err, 1.0e-4);
            const fac = std.math.clamp(0.9 * std.math.pow(f64, safe_err, -0.25), 0.5, 2.5);
            h = @min(h * fac, 0.2);
        } else {
            stats.rejected_steps += 1;
            const fac = std.math.clamp(0.9 * std.math.pow(f64, err, -0.25), 0.2, 0.8);
            h *= fac;
        }
    }

    return stats;
}
