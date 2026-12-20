const std = @import("std");
const cox_math = @import("cox_math.zig");

pub const CoxWorkspace = struct {
    n: usize,
    p: usize,
    eta: []f64,
    w: []f64,
    risk_sum: []f64,
    grad_eta: []f64,
    hess_eta: []f64,
    res: []f64,
    beta: []f64,
    beta_prev: []f64,
    beta_try: []f64,
    eta_try: []f64,
    active: []u8,

    pub fn init(alloc: std.mem.Allocator, n: usize, p: usize) !CoxWorkspace {
        return .{
            .n = n,
            .p = p,
            .eta = try alloc.alloc(f64, n),
            .w = try alloc.alloc(f64, n),
            .risk_sum = try alloc.alloc(f64, n),
            .grad_eta = try alloc.alloc(f64, n),
            .hess_eta = try alloc.alloc(f64, n),
            .res = try alloc.alloc(f64, n),
            .beta = try alloc.alloc(f64, p),
            .beta_prev = try alloc.alloc(f64, p),
            .beta_try = try alloc.alloc(f64, p),
            .eta_try = try alloc.alloc(f64, n),
            .active = try alloc.alloc(u8, p),
        };
    }

    pub fn zeroBeta(self: *CoxWorkspace) void {
        @memset(self.beta, 0.0);
        @memset(self.eta, 0.0);
        @memset(self.active, 0);
    }
};

pub const CoxStepResult = struct {
    neg_log_lik: f64,
    kkt_max_violation: f64,
    outer_iters: usize,
    inner_sweeps: usize,
    nnz: usize,
};

/// Evaluates Breslow log partial likelihood, sample score d(ell)/d(eta_i),
/// and diagonal Fisher/Hessian -d^2(ell)/d(eta_i)^2 in O(N) backward+forward passes.
pub fn evalBreslowLikelihood(
    cohort: *const cox_math.Cohort,
    eta: []const f64,
    w: []f64,
    risk_sum: []f64,
    grad_eta: ?[]f64,
    hess_eta: ?[]f64,
) f64 {
    const n = cohort.n;
    const nb = cohort.n_blocks;

    // Shift eta by max for numerical stability of exp()
    var eta_max: f64 = -1e30;
    for (eta) |v| {
        if (v > eta_max) eta_max = v;
    }
    eta_max = std.math.clamp(eta_max, -20.0, 20.0);

    for (0..n) |i| {
        const shifted = std.math.clamp(eta[i] - eta_max, -40.0, 20.0);
        w[i] = @exp(shifted);
    }

    // Backward pass: risk_sum[b] = sum_{j in R(t_b)} w[j]
    var r_acc: f64 = 0.0;
    var ll: f64 = 0.0;
    var b_rev: usize = nb;
    while (b_rev > 0) {
        b_rev -= 1;
        const s = cohort.block_start[b_rev];
        const e = cohort.block_start[b_rev + 1];
        for (s..e) |i| {
            r_acc += w[i];
            if (cohort.status[i] != 0) {
                ll += eta[i] - eta_max;
            }
        }
        risk_sum[b_rev] = @max(r_acc, 1e-18);
        const d_b = cohort.block_events[b_rev];
        if (d_b > 0.0) {
            ll -= d_b * @log(risk_sum[b_rev]);
        }
    }

    if (grad_eta != null or hess_eta != null) {
        var c1: f64 = 0.0;
        var c2: f64 = 0.0;
        for (0..nb) |b| {
            const d_b = cohort.block_events[b];
            if (d_b > 0.0) {
                const inv_r = 1.0 / risk_sum[b];
                c1 += d_b * inv_r;
                c2 += d_b * inv_r * inv_r;
            }
            const s = cohort.block_start[b];
            const e = cohort.block_start[b + 1];
            for (s..e) |i| {
                const wc1 = w[i] * c1;
                if (grad_eta) |g| {
                    const ev: f64 = @floatFromInt(cohort.status[i]);
                    g[i] = ev - wc1;
                }
                if (hess_eta) |h| {
                    const h_val = wc1 - (w[i] * w[i]) * c2;
                    h[i] = @max(h_val, 1e-8);
                }
            }
        }
    }

    return -ll / @as(f64, @floatFromInt(n));
}

/// Computes lambda_max = max_j |(1/N) * sum_i x_{ij} * g_i(0)|.
pub fn computeLambdaMax(cohort: *const cox_math.Cohort, ws: *CoxWorkspace) f64 {
    @memset(ws.eta, 0.0);
    _ = evalBreslowLikelihood(cohort, ws.eta, ws.w, ws.risk_sum, ws.grad_eta, null);
    const inv_n = 1.0 / @as(f64, @floatFromInt(cohort.n));
    var lmax: f64 = 0.0;
    for (0..cohort.p) |j| {
        const col = cohort.x_col[j * cohort.n .. (j + 1) * cohort.n];
        var dot: f64 = 0.0;
        for (0..cohort.n) |i| {
            dot += col[i] * ws.grad_eta[i];
        }
        const abs_g = @abs(dot * inv_n);
        if (abs_g > lmax) lmax = abs_g;
    }
    return lmax;
}

fn l1Norm(beta: []const f64) f64 {
    var s: f64 = 0.0;
    for (beta) |b| s += @abs(b);
    return s;
}

fn kktViolation(cohort: *const cox_math.Cohort, ws: *CoxWorkspace, lambda: f64) f64 {
    const inv_n = 1.0 / @as(f64, @floatFromInt(cohort.n));
    var max_v: f64 = 0.0;
    for (0..cohort.p) |j| {
        const col = cohort.x_col[j * cohort.n .. (j + 1) * cohort.n];
        var g_j: f64 = 0.0;
        for (0..cohort.n) |i| {
            g_j -= col[i] * ws.grad_eta[i];
        }
        g_j *= inv_n;

        const bj = ws.beta[j];
        var viol: f64 = 0.0;
        if (bj > 1e-12) {
            viol = @abs(g_j + lambda);
        } else if (bj < -1e-12) {
            viol = @abs(g_j - lambda);
        } else {
            viol = @max(@abs(g_j) - lambda, 0.0);
        }
        if (viol > max_v) max_v = viol;
    }
    return max_v;
}

/// Solves penalized Coxnet objective for a fixed lambda using warm-started
/// proximal Newton outer loops + active-set cyclic coordinate descent + line search.
pub fn fitSingleLambda(
    cohort: *const cox_math.Cohort,
    ws: *CoxWorkspace,
    lambda: f64,
    max_outer: usize,
    tol: f64,
) CoxStepResult {
    const n = cohort.n;
    const p = cohort.p;
    const inv_n = 1.0 / @as(f64, @floatFromInt(n));

    // Sync eta = X * beta
    @memset(ws.eta, 0.0);
    for (0..p) |j| {
        if (ws.beta[j] != 0.0) {
            ws.active[j] = 1;
            const col = cohort.x_col[j * n .. (j + 1) * n];
            const bj = ws.beta[j];
            for (0..n) |i| ws.eta[i] += col[i] * bj;
        } else {
            ws.active[j] = 0;
        }
    }

    var cur_nll = evalBreslowLikelihood(cohort, ws.eta, ws.w, ws.risk_sum, ws.grad_eta, ws.hess_eta);
    var cur_obj = cur_nll + lambda * l1Norm(ws.beta);

    var outer_iters: usize = 0;
    var inner_sweeps: usize = 0;

    while (outer_iters < max_outer) {
        outer_iters += 1;
        @memcpy(ws.beta_prev, ws.beta);

        // Initialize working residuals r_i = g_i / h_i for IRLS quadratic subproblem
        for (0..n) |i| {
            ws.res[i] = ws.grad_eta[i] / ws.hess_eta[i];
        }

        // First full KKT scan to admit strong/violating coordinates into active set
        var admitted = false;
        for (0..p) |j| {
            const col = cohort.x_col[j * n .. (j + 1) * n];
            var dot_hr: f64 = 0.0;
            var v_j: f64 = 0.0;
            for (0..n) |i| {
                const hxi = ws.hess_eta[i] * col[i];
                dot_hr += hxi * ws.res[i];
                v_j += hxi * col[i];
            }
            dot_hr *= inv_n;
            v_j = @max(v_j * inv_n, 1e-12);
            const u_j = dot_hr + v_j * ws.beta[j];
            const new_b = cox_math.softThreshold(u_j, lambda) / v_j;
            const delta = new_b - ws.beta[j];
            if (@abs(delta) > 1e-12) {
                ws.beta[j] = new_b;
                ws.active[j] = 1;
                admitted = true;
                for (0..n) |i| {
                    ws.res[i] -= col[i] * delta;
                }
            }
        }
        inner_sweeps += 1;

        if (!admitted and outer_iters > 1) {
            break;
        }

        // Cyclic coordinate descent on active set until inner convergence
        for (0..64) |_| {
            inner_sweeps += 1;
            var max_inner_diff: f64 = 0.0;
            for (0..p) |j| {
                if (ws.active[j] == 0) continue;
                const col = cohort.x_col[j * n .. (j + 1) * n];
                var dot_hr: f64 = 0.0;
                var v_j: f64 = 0.0;
                for (0..n) |i| {
                    const hxi = ws.hess_eta[i] * col[i];
                    dot_hr += hxi * ws.res[i];
                    v_j += hxi * col[i];
                }
                dot_hr *= inv_n;
                v_j = @max(v_j * inv_n, 1e-12);
                const u_j = dot_hr + v_j * ws.beta[j];
                const new_b = cox_math.softThreshold(u_j, lambda) / v_j;
                const delta = new_b - ws.beta[j];
                if (@abs(delta) > 1e-14) {
                    ws.beta[j] = new_b;
                    if (@abs(delta) > max_inner_diff) max_inner_diff = @abs(delta);
                    for (0..n) |i| {
                        ws.res[i] -= col[i] * delta;
                    }
                }
            }
            if (max_inner_diff < tol * 0.25) break;
        }

        // Backtracking line search along Newton step d = beta - beta_prev
        var max_step: f64 = 0.0;
        for (0..p) |j| {
            const d = @abs(ws.beta[j] - ws.beta_prev[j]);
            if (d > max_step) max_step = d;
        }
        if (max_step < tol * 0.1) {
            cur_nll = evalBreslowLikelihood(cohort, ws.eta, ws.w, ws.risk_sum, ws.grad_eta, ws.hess_eta);
            break;
        }

        var alpha: f64 = 1.0;
        var accepted = false;
        for (0..12) |_| {
            for (0..p) |j| {
                ws.beta_try[j] = ws.beta_prev[j] + alpha * (ws.beta[j] - ws.beta_prev[j]);
            }
            @memset(ws.eta_try, 0.0);
            for (0..p) |j| {
                const bt = ws.beta_try[j];
                if (bt != 0.0) {
                    const col = cohort.x_col[j * n .. (j + 1) * n];
                    for (0..n) |i| ws.eta_try[i] += col[i] * bt;
                }
            }
            const try_nll = evalBreslowLikelihood(cohort, ws.eta_try, ws.w, ws.risk_sum, null, null);
            const try_obj = try_nll + lambda * l1Norm(ws.beta_try);
            if (try_obj <= cur_obj + 1e-11) {
                @memcpy(ws.beta, ws.beta_try);
                @memcpy(ws.eta, ws.eta_try);
                cur_nll = evalBreslowLikelihood(cohort, ws.eta, ws.w, ws.risk_sum, ws.grad_eta, ws.hess_eta);
                cur_obj = cur_nll + lambda * l1Norm(ws.beta);
                accepted = true;
                break;
            }
            alpha *= 0.5;
        }

        if (!accepted) {
            @memcpy(ws.beta, ws.beta_prev);
            break;
        }

        const viol = kktViolation(cohort, ws, lambda);
        if (viol < tol and max_step < tol) break;
    }

    var nnz: usize = 0;
    for (ws.beta) |b| {
        if (@abs(b) > 1e-9) nnz += 1;
    }

    return .{
        .neg_log_lik = cur_nll,
        .kkt_max_violation = kktViolation(cohort, ws, lambda),
        .outer_iters = outer_iters,
        .inner_sweeps = inner_sweeps,
        .nnz = nnz,
    };
}
