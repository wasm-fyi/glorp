//! Knight-Ruiz (2013) Doubly-Stochastic Matrix Balancing for Symmetric CSR Hi-C Maps
const std = @import("std");
const hic = @import("hic_matrix.zig");

pub const KrResult = struct {
    x: []f64,
    active_bins: u32,
    outer_iters: u32,
    inner_cg_steps: u32,
    final_residual: f64,
};

const Vec4f = @Vector(4, f32);
const Vec2d = @Vector(2, f64);

/// Relaxed-SIMD FMA dot product helper for f64 slices
inline fn dotF64Simd(a: []const f64, b: []const f64) f64 {
    const n = a.len;
    var acc: Vec2d = @splat(0.0);
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const va: Vec2d = .{ a[i], a[i + 1] };
        const vb: Vec2d = .{ b[i], b[i + 1] };
        acc = @mulAdd(Vec2d, va, vb, acc);
    }
    var sum = acc[0] + acc[1];
    while (i < n) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

/// Relaxed-SIMD FMA axpy: y += alpha * x
inline fn axpyF64Simd(y: []f64, x: []const f64, alpha: f64) void {
    const n = y.len;
    const va: Vec2d = @splat(alpha);
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const vx: Vec2d = .{ x[i], x[i + 1] };
        const vy: Vec2d = .{ y[i], y[i + 1] };
        const res = @mulAdd(Vec2d, va, vx, vy);
        y[i] = res[0];
        y[i + 1] = res[1];
    }
    while (i < n) : (i += 1) {
        y[i] += alpha * x[i];
    }
}

/// Relaxed-SIMD f32 FMA accumulator (explicitly emits f32x4.relaxed_madd under +relaxed_simd)
pub fn simdQuantizedErrorSum(vec: []const f64) f32 {
    const n = vec.len;
    var acc: Vec4f = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const v: Vec4f = .{
            @floatCast(vec[i]),
            @floatCast(vec[i + 1]),
            @floatCast(vec[i + 2]),
            @floatCast(vec[i + 3]),
        };
        acc = @mulAdd(Vec4f, v, v, acc);
    }
    var sum: f32 = acc[0] + acc[1] + acc[2] + acc[3];
    while (i < n) : (i += 1) {
        const fv: f32 = @floatCast(vec[i]);
        sum += fv * fv;
    }
    return sum;
}

fn csrMatVecActive(csr: *const hic.SymmetricCsr, active: []const bool, v: []const f64, out: []f64) void {
    const n = csr.n_bins;
    for (0..n) |i| {
        if (!active[i]) {
            out[i] = 0.0;
            continue;
        }
        const s = csr.row_ptr[i];
        const e = csr.row_ptr[i + 1];
        var sum: f64 = 0.0;
        for (s..e) |idx| {
            const j = csr.col_idx[idx];
            sum += csr.raw_vals[idx] * v[j];
        }
        out[i] = sum;
    }
}

/// Knight-Ruiz (2013) Newton-CG matrix balancing algorithm:
/// Finds positive vector x such that diag(x) * A * diag(x) * 1 = 1 on active bins,
/// then writes balanced entries into csr.bal_vals.
pub fn knightRuizBalance(alloc: std.mem.Allocator, csr: *hic.SymmetricCsr) !KrResult {
    const n = csr.n_bins;
    const active = try alloc.alloc(bool, n);
    const x = try alloc.alloc(f64, n);
    const x_ap = try alloc.alloc(f64, n);
    const g = try alloc.alloc(f64, n);
    const r = try alloc.alloc(f64, n);
    const p = try alloc.alloc(f64, n);
    const d = try alloc.alloc(f64, n);
    const w = try alloc.alloc(f64, n);
    const z = try alloc.alloc(f64, n);
    const y = try alloc.alloc(f64, n);
    const diag_b = try alloc.alloc(f64, n);
    const ax = try alloc.alloc(f64, n);

    var n_active: u32 = 0;
    for (0..n) |i| {
        const s = csr.row_ptr[i];
        const e = csr.row_ptr[i + 1];
        var row_sum: f64 = 0.0;
        for (s..e) |idx| {
            row_sum += csr.raw_vals[idx];
        }
        if (row_sum > 1.0e-6) {
            active[i] = true;
            x[i] = 1.0 / @sqrt(row_sum);
            n_active += 1;
        } else {
            active[i] = false;
            x[i] = 0.0;
        }
    }

    const tol: f64 = 1.0e-6;
    const g_stop_base: f64 = tol * @sqrt(@as(f64, @floatFromInt(@max(n_active, 1))));
    var eta: f64 = 0.1;
    var delta: f64 = 0.1;
    var Delta: f64 = 3.0;
    const delta_min: f64 = 0.1;
    var outer_iters: u32 = 0;
    var inner_steps: u32 = 0;

    csrMatVecActive(csr, active, x, ax);
    for (0..n) |i| {
        g[i] = if (active[i]) (x[i] * ax[i] - 1.0) else 0.0;
    }
    var norm_g = @sqrt(dotF64Simd(g, g));
    var norm_g_0 = norm_g;

    while (norm_g > g_stop_base and outer_iters < 25) {
        outer_iters += 1;

        // Jacobi preconditioner diag(B) = diag(x * (Ax) + x^2 * diag(A)) ~ 1 + x_i^2 * A_ii
        for (0..n) |i| {
            if (!active[i]) {
                diag_b[i] = 1.0;
                continue;
            }
            var a_ii: f64 = 0.0;
            const s = csr.row_ptr[i];
            const e = csr.row_ptr[i + 1];
            for (s..e) |idx| {
                if (csr.col_idx[idx] == i) {
                    a_ii = csr.raw_vals[idx];
                    break;
                }
            }
            diag_b[i] = @max(1.0e-6, x[i] * ax[i] + x[i] * x[i] * a_ii);
        }

        // Inner Steihaug-CG solve for Newton step d: B(x) * d = -g
        const inner_tol = eta * norm_g;
        for (0..n) |i| {
            d[i] = 0.0;
            r[i] = -g[i];
            z[i] = if (active[i]) r[i] / diag_b[i] else 0.0;
            p[i] = z[i];
        }
        var rz_old = dotF64Simd(r, z);
        var norm_r = @sqrt(dotF64Simd(r, r));

        var cg_it: u32 = 0;
        while (norm_r > inner_tol and cg_it < 30) {
            cg_it += 1;
            inner_steps += 1;

            // w = B(x) * p = diag(x * ax) * p + diag(x) * A * (diag(x) * p)
            for (0..n) |i| {
                x_ap[i] = x[i] * p[i];
            }
            csrMatVecActive(csr, active, x_ap, y);
            for (0..n) |i| {
                w[i] = if (active[i]) (ax[i] * p[i] * x[i] + x[i] * y[i]) else 0.0;
            }

            const pw = dotF64Simd(p, w);
            if (pw <= 1.0e-18) {
                // Non-positive curvature: move to trust-region boundary
                const dd = dotF64Simd(d, d);
                const dp = dotF64Simd(d, p);
                const pp = @max(1.0e-18, dotF64Simd(p, p));
                const tau = (-dp + @sqrt(@max(0.0, dp * dp + pp * (Delta * Delta - dd)))) / pp;
                axpyF64Simd(d, p, tau);
                break;
            }

            const alpha = rz_old / pw;
            const d_prev_norm2 = dotF64Simd(d, d);
            axpyF64Simd(d, p, alpha);
            const d_new_norm2 = dotF64Simd(d, d);

            if (d_new_norm2 > Delta * Delta) {
                // Step hits trust-region radius Delta: backtrack to boundary
                axpyF64Simd(d, p, -alpha);
                const dp = dotF64Simd(d, p);
                const pp = @max(1.0e-18, dotF64Simd(p, p));
                const tau = (-dp + @sqrt(@max(0.0, dp * dp + pp * (Delta * Delta - d_prev_norm2)))) / pp;
                axpyF64Simd(d, p, tau);
                break;
            }

            axpyF64Simd(r, w, -alpha);
            norm_r = @sqrt(dotF64Simd(r, r));
            if (norm_r <= inner_tol) break;

            for (0..n) |i| {
                z[i] = if (active[i]) r[i] / diag_b[i] else 0.0;
            }
            const rz_new = dotF64Simd(r, z);
            const beta = rz_new / @max(1.0e-30, rz_old);
            for (0..n) |i| {
                p[i] = z[i] + beta * p[i];
            }
            rz_old = rz_new;
        }

        // Evaluate candidate x_trial = x * (1 + d) or damped step keeping x > 0
        var step_scale: f64 = 1.0;
        for (0..n) |i| {
            if (active[i]) {
                // d represents relative perturbation dx_i / x_i when B = diag(x) A diag(x) + ...
                // Ensure x_i + x_i * d_i > 0.05 * x_i
                const cand = 1.0 + step_scale * d[i];
                if (cand < 0.1) {
                    const max_s = (0.1 - 1.0) / @min(-1.0e-9, d[i]);
                    if (max_s > 0.0 and max_s < step_scale) {
                        step_scale = max_s;
                    }
                }
            }
        }

        for (0..n) |i| {
            if (active[i]) {
                x_ap[i] = x[i] * (1.0 + step_scale * d[i]);
            } else {
                x_ap[i] = 0.0;
            }
        }

        csrMatVecActive(csr, active, x_ap, y);
        var norm_g_new_sq: f64 = 0.0;
        for (0..n) |i| {
            if (active[i]) {
                const gi = x_ap[i] * y[i] - 1.0;
                norm_g_new_sq += gi * gi;
            }
        }
        const norm_g_new = @sqrt(norm_g_new_sq);

        // Actual vs predicted reduction check
        const rho = if (norm_g_new < norm_g) (norm_g - norm_g_new) / @max(1.0e-12, norm_g) else -1.0;
        if (rho > 0.0) {
            for (0..n) |i| {
                x[i] = x_ap[i];
                ax[i] = y[i];
                g[i] = if (active[i]) (x[i] * ax[i] - 1.0) else 0.0;
            }
            const ratio = norm_g_new / @max(1.0e-18, norm_g);
            norm_g = norm_g_new;
            eta = @min(0.1, @max(1.0e-4, ratio * ratio));
            if (rho > 0.25 and step_scale > 0.99) {
                Delta = @min(10.0, Delta * 1.5);
            }
        } else {
            Delta = @max(delta_min, Delta * 0.5);
            eta = @min(0.5, eta * 1.5);
            if (Delta <= delta_min and delta < 1.0e-6) break;
            delta *= 0.5;
        }
        norm_g_0 = @min(norm_g_0, norm_g);
    }

    // Apply symmetric scaling diag(x) * A * diag(x) to bal_vals
    for (0..n) |i| {
        const s = csr.row_ptr[i];
        const e = csr.row_ptr[i + 1];
        const xi = x[i];
        for (s..e) |idx| {
            const j = csr.col_idx[idx];
            csr.bal_vals[idx] = xi * csr.raw_vals[idx] * x[j];
        }
    }

    const simd_err = simdQuantizedErrorSum(g);
    const final_res = @sqrt(@as(f64, simd_err) / @as(f64, @floatFromInt(@max(n_active, 1))));

    return .{
        .x = x,
        .active_bins = n_active,
        .outer_iters = outer_iters,
        .inner_cg_steps = inner_steps,
        .final_residual = final_res,
    };
}
