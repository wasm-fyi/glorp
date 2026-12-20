const std = @import("std");
const logistic = @import("logistic.zig");

pub const LbfgsResult = struct {
    initial_loss: f64,
    final_loss: f64,
    grad_norm: f64,
    iters: usize,
    total_evals: usize,
    last_step_alpha: f64,
};

inline fn dot(a: []const f64, b: []const f64) f64 {
    var s: f64 = 0.0;
    for (0..a.len) |i| s += a[i] * b[i];
    return s;
}

/// Fits L2-regularized multinomial logistic regression using Nocedal two-loop L-BFGS
/// with an `m`-pair history ring buffer `(s_k, y_k)` and Armijo backtracking line search.
pub fn optimizeLbfgs(
    alloc: std.mem.Allocator,
    ds: *const logistic.Dataset,
    params: []f64,
    l2_lambda: f64,
    m_history: usize,
    max_iters: usize,
    grad_tol: f64,
    loss_trace_out: []f64,
    rho_trace_out: []f64,
) !LbfgsResult {
    const p = params.len;
    const g = try alloc.alloc(f64, p);
    const g_new = try alloc.alloc(f64, p);
    const x_new = try alloc.alloc(f64, p);
    const dir = try alloc.alloc(f64, p);
    const logits = try alloc.alloc(f64, ds.n_classes);

    // Ring buffer of m history pairs (s_k, y_k) and rho_k = 1 / (y_k . s_k)
    const s_ring = try alloc.alloc(f64, m_history * p);
    const y_ring = try alloc.alloc(f64, m_history * p);
    const rho = try alloc.alloc(f64, m_history);
    const alpha_hist = try alloc.alloc(f64, m_history);

    var head: usize = 0; // oldest slot when count == m_history, or next write index
    var count: usize = 0;
    var gamma: f64 = 1.0;

    var f_cur = logistic.evalObjectiveAndGrad(ds, params, l2_lambda, g, logits);
    const initial_loss = f_cur;
    var total_evals: usize = 1;
    var iters: usize = 0;
    var last_alpha: f64 = 1.0;

    const c1: f64 = 1.0e-4;

    while (iters < max_iters) {
        const g_norm = @sqrt(dot(g, g));
        if (iters < loss_trace_out.len) {
            loss_trace_out[iters] = f_cur;
        }
        if (g_norm <= grad_tol) break;

        // Two-loop L-BFGS recursion to compute dir = -H_k * g
        for (0..p) |i| dir[i] = -g[i];

        // Backward loop (newest -> oldest)
        var offset: usize = count;
        while (offset > 0) {
            offset -= 1;
            const slot = (head + m_history - count + offset) % m_history;
            const s_k = s_ring[slot * p .. (slot + 1) * p];
            const y_k = y_ring[slot * p .. (slot + 1) * p];
            const a = rho[slot] * dot(s_k, dir);
            alpha_hist[offset] = a;
            for (0..p) |i| {
                dir[i] -= a * y_k[i];
            }
        }

        // Initial inverse Hessian approximation scaling H_k^0 = gamma * I
        for (0..p) |i| dir[i] *= gamma;

        // Forward loop (oldest -> newest)
        for (0..count) |k_idx| {
            const slot = (head + m_history - count + k_idx) % m_history;
            const s_k = s_ring[slot * p .. (slot + 1) * p];
            const y_k = y_ring[slot * p .. (slot + 1) * p];
            const beta = rho[slot] * dot(y_k, dir);
            const coeff = alpha_hist[k_idx] - beta;
            for (0..p) |i| {
                dir[i] += coeff * s_k[i];
            }
        }

        var dg = dot(g, dir);
        if (dg >= 0.0) {
            // Non-descent direction guard: reset history and fall back to steepest descent
            count = 0;
            gamma = 1.0;
            for (0..p) |i| dir[i] = -g[i];
            dg = dot(g, dir);
        }

        // Backtracking Armijo line search
        var step: f64 = 1.0;
        var f_next: f64 = f_cur;
        var accepted = false;
        for (0..24) |_| {
            for (0..p) |i| {
                x_new[i] = params[i] + step * dir[i];
            }
            f_next = logistic.evalObjectiveAndGrad(ds, x_new, l2_lambda, g_new, logits);
            total_evals += 1;
            if (f_next <= f_cur + c1 * step * dg) {
                accepted = true;
                break;
            }
            step *= 0.5;
        }

        if (!accepted) break;
        last_alpha = step;

        // Push (s_k, y_k) into ring buffer if curvature condition holds
        const write_slot = head;
        const s_slot = s_ring[write_slot * p .. (write_slot + 1) * p];
        const y_slot = y_ring[write_slot * p .. (write_slot + 1) * p];
        var sy: f64 = 0.0;
        var yy: f64 = 0.0;
        var ss: f64 = 0.0;
        for (0..p) |i| {
            const si = x_new[i] - params[i];
            const yi = g_new[i] - g[i];
            s_slot[i] = si;
            y_slot[i] = yi;
            sy += si * yi;
            yy += yi * yi;
            ss += si * si;
        }

        if (sy > 1.0e-10 * @sqrt(ss * yy) and yy > 1.0e-20) {
            const r_val = 1.0 / sy;
            rho[write_slot] = r_val;
            gamma = sy / yy;
            if (iters < rho_trace_out.len) {
                rho_trace_out[iters] = r_val;
            }
            head = (head + 1) % m_history;
            if (count < m_history) count += 1;
        }

        @memcpy(params, x_new);
        @memcpy(g, g_new);
        f_cur = f_next;
        iters += 1;
    }

    return .{
        .initial_loss = initial_loss,
        .final_loss = f_cur,
        .grad_norm = @sqrt(dot(g, g)),
        .iters = iters,
        .total_evals = total_evals,
        .last_step_alpha = last_alpha,
    };
}
