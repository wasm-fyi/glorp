const std = @import("std");
const mat = @import("matrix.zig");
const svd = @import("svd.zig");

pub const RpcaResult = struct {
    iters: usize,
    rank_l: usize,
    nnz_s: usize,
    rel_err: f64,
    nuclear_norm_l: f64,
    l1_norm_s: f64,
};

pub const RpcaSolver = struct {
    l: mat.Matrix,
    s: mat.Matrix,
    y: mat.Matrix,
    tmp: mat.Matrix,
    svd_ws: svd.SvdWorkspace,
    work_u: []f64,
    work_v: []f64,

    pub fn init(alloc: std.mem.Allocator, max_m: usize, max_n: usize) !RpcaSolver {
        return .{
            .l = try mat.Matrix.init(alloc, max_m, max_n),
            .s = try mat.Matrix.init(alloc, max_m, max_n),
            .y = try mat.Matrix.init(alloc, max_m, max_n),
            .tmp = try mat.Matrix.init(alloc, max_m, max_n),
            .svd_ws = try svd.SvdWorkspace.init(alloc, max_m, max_n),
            .work_u = try alloc.alloc(f64, @max(max_m, max_n)),
            .work_v = try alloc.alloc(f64, @max(max_m, max_n)),
        };
    }

    /// Inexact Augmented Lagrange Multiplier (IALM) for Principal Component Pursuit:
    ///   min ||L||_* + lambda * ||S||_1   s.t. D = L + S
    pub fn solve(
        self: *RpcaSolver,
        d: mat.Matrix,
        lambda_override: f64,
        tol: f64,
        max_iters: usize,
    ) RpcaResult {
        const m = d.rows;
        const n = d.cols;
        const len = m * n;

        var l = mat.Matrix{ .rows = m, .cols = n, .data = self.l.data[0..len] };
        var s = mat.Matrix{ .rows = m, .cols = n, .data = self.s.data[0..len] };
        var y = mat.Matrix{ .rows = m, .cols = n, .data = self.y.data[0..len] };
        var tmp = mat.Matrix{ .rows = m, .cols = n, .data = self.tmp.data[0..len] };

        l.fillZero();
        s.fillZero();

        const max_mn: f64 = @floatFromInt(@max(m, n));
        const lambda = if (lambda_override > 0.0) lambda_override else 1.0 / @sqrt(max_mn);

        const d_norm_f = d.frobNorm();
        if (d_norm_f == 0.0) {
            return .{ .iters = 0, .rank_l = 0, .nnz_s = 0, .rel_err = 0.0, .nuclear_norm_l = 0.0, .l1_norm_s = 0.0 };
        }

        const two_norm = d.spectralNorm(self.work_u, self.work_v, 14);
        const inf_norm = d.infNorm();
        const dual_norm = @max(two_norm, inf_norm / lambda);
        const inv_dual = if (dual_norm > 0.0) 1.0 / dual_norm else 1.0;
        for (0..len) |i| {
            y.data[i] = d.data[i] * inv_dual;
        }

        var mu: f64 = 1.25 / @max(two_norm, 1e-9);
        const mu_bar: f64 = mu * 1.0e7;
        const rho: f64 = 1.5;

        var iter: usize = 0;
        var rank_l: usize = 0;
        var nnz_s: usize = 0;
        var rel_err: f64 = 1.0;

        while (iter < max_iters) : (iter += 1) {
            const inv_mu = 1.0 / mu;

            // S_{k+1} = shrink(D - L_k + Y_k / mu, lambda / mu)
            for (0..len) |i| {
                tmp.data[i] = d.data[i] - l.data[i] + y.data[i] * inv_mu;
            }
            nnz_s = mat.Matrix.softThreshold(s, tmp, lambda * inv_mu);

            // L_{k+1} = D_{1/mu}(D - S_{k+1} + Y_k / mu)
            for (0..len) |i| {
                tmp.data[i] = d.data[i] - s.data[i] + y.data[i] * inv_mu;
            }
            rank_l = self.svd_ws.svt(l, tmp, inv_mu);

            // Residual Z = D - L_{k+1} - S_{k+1}, Y_{k+1} = Y_k + mu * Z
            var res_sq: f64 = 0.0;
            for (0..len) |i| {
                const z = d.data[i] - l.data[i] - s.data[i];
                res_sq += z * z;
                y.data[i] += mu * z;
            }
            rel_err = @sqrt(res_sq) / d_norm_f;
            if (rel_err < tol) {
                iter += 1;
                break;
            }
            mu = @min(mu * rho, mu_bar);
        }

        // Compute nuclear norm ||L||_* from shrunk singular values & ||S||_1
        const min_mn = @min(m, n);
        const last_tau = 1.0 / mu;
        var nuc: f64 = 0.0;
        for (0..min_mn) |j| {
            const sig = self.svd_ws.sigma[j];
            if (sig > last_tau) nuc += (sig - last_tau);
        }
        var l1: f64 = 0.0;
        for (0..len) |i| l1 += @abs(s.data[i]);

        return .{
            .iters = iter,
            .rank_l = rank_l,
            .nnz_s = nnz_s,
            .rel_err = rel_err,
            .nuclear_norm_l = nuc,
            .l1_norm_s = l1,
        };
    }
};
