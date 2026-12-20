const std = @import("std");
const mat = @import("matrix.zig");

pub const ErcResult = struct {
    weights: []f64,
    risk_contrib: []f64,
    marginal_risk: []f64,
    port_vol: f64,
    div_ratio: f64,
    max_rc_error: f64,
    iterations: u32,
    converged: bool,
};

/// Solves Equal Risk Contribution / general Risk Budgeting portfolio:
///   RC_i(w) = w_i * (Sigma * w)_i / (w^T Sigma w) = b_i
/// using Spinu (2013) / Griveau-Billion et al. (2013) Cyclical Coordinate Descent
/// on the strictly convex barrier problem min_{x>0} 0.5 x^T Sigma x - sum b_i ln(x_i).
pub fn solveErcCcd(
    alloc: std.mem.Allocator,
    cov: mat.SymMatrix,
    budgets: []const f64,
    tol: f64,
    max_sweeps: u32,
) !ErcResult {
    const n = cov.n;
    const x = try alloc.alloc(f64, n);
    const sx = try alloc.alloc(f64, n);
    const weights = try alloc.alloc(f64, n);
    const risk_contrib = try alloc.alloc(f64, n);
    const marginal_risk = try alloc.alloc(f64, n);

    // Initialize with inverse-volatility scaled by sqrt(b_i)
    var sum_x0: f64 = 0.0;
    for (0..n) |i| {
        const sigma_ii = @max(cov.get(i, i), 1e-12);
        x[i] = @sqrt(budgets[i] / sigma_ii);
        sum_x0 += x[i];
    }
    for (0..n) |i| {
        x[i] /= sum_x0;
    }

    cov.matvec(x, sx);

    var iters: u32 = 0;
    var converged = false;
    var max_err: f64 = 1.0;

    while (iters < max_sweeps) {
        iters += 1;
        var max_dx: f64 = 0.0;

        for (0..n) |i| {
            const a = cov.get(i, i);
            const c_i = sx[i] - a * x[i]; // (Sigma * x)_{i, -i}
            const bi = budgets[i];
            const disc = @sqrt(c_i * c_i + 4.0 * a * bi);

            // Numerically stable positive root of a * x_i^2 + c_i * x_i - b_i = 0
            const x_new = if (c_i >= 0.0)
                (2.0 * bi) / (c_i + disc)
            else
                (-c_i + disc) / (2.0 * a);

            const dx = x_new - x[i];
            if (@abs(dx) > max_dx) max_dx = @abs(dx);
            x[i] = x_new;

            // Incremental update of s = Sigma * x in O(N)
            for (0..n) |k| {
                sx[k] += cov.get(k, i) * dx;
            }
        }

        // Periodically recompute exact sx = Sigma * x to eliminate drift
        if ((iters & 7) == 0 or max_dx < tol * 10.0) {
            cov.matvec(x, sx);
            var sum_x: f64 = 0.0;
            for (0..n) |i| sum_x += x[i];
            const inv_sx = 1.0 / sum_x;
            for (0..n) |i| weights[i] = x[i] * inv_sx;

            const port_var = cov.quadForm(weights);
            max_err = 0.0;
            for (0..n) |i| {
                const sw_i = sx[i] * inv_sx;
                const rc_i = (weights[i] * sw_i) / port_var;
                const err = @abs(rc_i - budgets[i]);
                if (err > max_err) max_err = err;
            }
            if (max_err < tol) {
                converged = true;
                break;
            }
        }
    }

    // Final normalization and risk metrics
    var sum_x: f64 = 0.0;
    for (0..n) |i| sum_x += x[i];
    const inv_sum = 1.0 / sum_x;
    for (0..n) |i| weights[i] = x[i] * inv_sum;

    cov.matvec(weights, sx);
    const port_var = cov.quadForm(weights);
    const port_vol = @sqrt(@max(port_var, 1e-18));

    var weighted_vol: f64 = 0.0;
    max_err = 0.0;
    for (0..n) |i| {
        marginal_risk[i] = sx[i] / port_vol;
        risk_contrib[i] = (weights[i] * sx[i]) / port_var;
        weighted_vol += weights[i] * @sqrt(@max(cov.get(i, i), 0.0));
        const err = @abs(risk_contrib[i] - budgets[i]);
        if (err > max_err) max_err = err;
    }

    return .{
        .weights = weights,
        .risk_contrib = risk_contrib,
        .marginal_risk = marginal_risk,
        .port_vol = port_vol,
        .div_ratio = weighted_vol / port_vol,
        .max_rc_error = max_err,
        .iterations = iters,
        .converged = converged,
    };
}

/// Computes naive inverse-volatility weights w_i ~ 1/sigma_i and its max RC error for comparison.
pub fn naiveInvVolError(alloc: std.mem.Allocator, cov: mat.SymMatrix, budgets: []const f64) !f64 {
    const n = cov.n;
    const w = try alloc.alloc(f64, n);
    const sw = try alloc.alloc(f64, n);
    var sum_w: f64 = 0.0;
    for (0..n) |i| {
        w[i] = budgets[i] / @sqrt(@max(cov.get(i, i), 1e-12));
        sum_w += w[i];
    }
    for (0..n) |i| w[i] /= sum_w;
    cov.matvec(w, sw);
    const pv = cov.quadForm(w);
    var max_err: f64 = 0.0;
    for (0..n) |i| {
        const rc = (w[i] * sw[i]) / pv;
        const err = @abs(rc - budgets[i]);
        if (err > max_err) max_err = err;
    }
    return max_err;
}
