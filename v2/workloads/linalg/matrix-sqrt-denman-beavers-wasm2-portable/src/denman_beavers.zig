const std = @import("std");
const linalg = @import("linalg.zig");

const Vec2 = @Vector(2, f64);

pub const DbResult = struct {
    y_sqrt: []f64,
    z_inv_sqrt: []f64,
    iters: usize,
    rel_sqrt_err: f64,
    rel_inv_err: f64,
};

/// Computes principal matrix square root Y = A^{1/2} and inverse Z = A^{-1/2}
/// via Higham's determinantal product-scaled Denman-Beavers iteration:
///   mu_k = exp(-(log|det(Y_k)| + log|det(Z_k)|) / (2 * n))
///   Y_{k+1} = 0.5 * (mu_k * Y_k + Z_k^{-1} / mu_k)
///   Z_{k+1} = 0.5 * (mu_k * Z_k + Y_k^{-1} / mu_k)
pub fn solveDenmanBeavers(
    alloc: std.mem.Allocator,
    a: []const f64,
    n: usize,
    max_iters: usize,
    tol: f64,
) !DbResult {
    const nn = n * n;
    const y = try alloc.alloc(f64, nn);
    const z = try alloc.alloc(f64, nn);
    const y_inv = try alloc.alloc(f64, nn);
    const z_inv = try alloc.alloc(f64, nn);
    const y_next = try alloc.alloc(f64, nn);
    const z_next = try alloc.alloc(f64, nn);
    const work = try alloc.alloc(f64, nn);
    defer {
        alloc.free(y_inv);
        alloc.free(z_inv);
        alloc.free(y_next);
        alloc.free(z_next);
        alloc.free(work);
    }

    @memcpy(y, a[0..nn]);
    @memset(z, 0.0);
    for (0..n) |i| z[i * n + i] = 1.0;

    var iters_done: usize = 0;
    const nf = @as(f64, @floatFromInt(n));

    for (0..max_iters) |iter| {
        iters_done = iter + 1;
        const log_det_y = try linalg.invertMatrixWithLogDet(alloc, y, y_inv, n);
        const log_det_z = try linalg.invertMatrixWithLogDet(alloc, z, z_inv, n);

        // Product scaling factor ensuring det(mu*Y * mu*Z) = 1
        var log_mu = -(log_det_y + log_det_z) / (2.0 * nf);
        if (log_mu > 12.0) log_mu = 12.0;
        if (log_mu < -12.0) log_mu = -12.0;
        const mu = @exp(log_mu);
        const inv_mu = 1.0 / mu;

        const c_half_mu: Vec2 = @splat(0.5 * mu);
        const c_half_inv_mu: Vec2 = @splat(0.5 * inv_mu);

        var idx: usize = 0;
        while (idx + 1 < nn) : (idx += 2) {
            const vy: Vec2 = .{ y[idx], y[idx + 1] };
            const vz: Vec2 = .{ z[idx], z[idx + 1] };
            const vy_inv: Vec2 = .{ y_inv[idx], y_inv[idx + 1] };
            const vz_inv: Vec2 = .{ z_inv[idx], z_inv[idx + 1] };
            const yn = c_half_mu * vy + c_half_inv_mu * vz_inv;
            const zn = c_half_mu * vz + c_half_inv_mu * vy_inv;
            y_next[idx] = yn[0];
            y_next[idx + 1] = yn[1];
            z_next[idx] = zn[0];
            z_next[idx + 1] = zn[1];
        }
        if (idx < nn) {
            y_next[idx] = 0.5 * (mu * y[idx] + inv_mu * z_inv[idx]);
            z_next[idx] = 0.5 * (mu * z[idx] + inv_mu * y_inv[idx]);
        }

        const step_diff = linalg.frobeniusDiffNorm(y_next, y);
        const y_norm = @max(linalg.frobeniusNorm(y_next), 1e-12);
        @memcpy(y, y_next);
        @memcpy(z, z_next);

        if (step_diff / y_norm < tol) {
            break;
        }
    }

    // Verify ||Y^2 - A||_F / ||A||_F
    linalg.matMul(y, y, work, n);
    const a_norm = @max(linalg.frobeniusNorm(a[0..nn]), 1e-12);
    const rel_sqrt_err = linalg.frobeniusDiffNorm(work, a[0..nn]) / a_norm;

    // Verify ||Y * Z - I||_F / sqrt(n)
    linalg.matMul(y, z, work, n);
    var err_yz: f64 = 0.0;
    for (0..n) |i| {
        for (0..n) |j| {
            const target: f64 = if (i == j) 1.0 else 0.0;
            const d = work[i * n + j] - target;
            err_yz += d * d;
        }
    }
    const rel_inv_err = @sqrt(err_yz) / @sqrt(nf);

    return .{
        .y_sqrt = y,
        .z_inv_sqrt = z,
        .iters = iters_done,
        .rel_sqrt_err = rel_sqrt_err,
        .rel_inv_err = rel_inv_err,
    };
}
