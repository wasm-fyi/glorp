const std = @import("std");
const blas = @import("simd_blas.zig");

pub const NmfStats = struct {
    init_err: f64,
    final_err: f64,
    rel_err: f64,
    iters: usize,
    factor_sum: f64,
};

/// Hierarchical Alternating Least Squares (HALS) for Frobenius NMF:
///   min_{W>=0, H>=0} 0.5 * ||V - W^T * H||_F^2
/// Layouts:
///   v: m x n (row-major), v_t: n x m (row-major transpose)
///   w_t: r x m (each rank-1 factor w_k is contiguous)
///   h: r x n (each rank-1 factor h_k is contiguous)
pub fn runHals(
    allocator: std.mem.Allocator,
    v: []const f64,
    v_t: []const f64,
    w_t: []f64,
    h: []f64,
    m: usize,
    n: usize,
    r: usize,
    max_iters: usize,
) !NmfStats {
    const p_mat = try allocator.alloc(f64, r * n);
    const q_mat = try allocator.alloc(f64, r * m);
    const gram = try allocator.alloc(f64, r * r);
    const grad = try allocator.alloc(f64, @max(m, n));
    const scratch_row = try allocator.alloc(f64, n);

    const v_norm = blas.vecNorm2(v);
    const init_err = blas.frobeniusReconstructionError(v, w_t, h, m, n, r, scratch_row);
    const eps: f64 = 1e-12;

    for (0..max_iters) |_| {
        // 1. Update H (r x n): P = W^T * V, G_W = W^T * W
        @memset(p_mat, 0.0);
        for (0..r) |k| {
            const pk = p_mat[k * n ..][0..n];
            const wk = w_t[k * m ..][0..m];
            for (0..m) |i| {
                const wik = wk[i];
                if (wik != 0.0) {
                    blas.vecAxpy(pk, wik, v[i * n ..][0..n]);
                }
            }
        }
        for (0..r) |a| {
            for (a..r) |b| {
                const dot = blas.vecDot(w_t[a * m ..][0..m], w_t[b * m ..][0..m]);
                gram[a * r + b] = dot;
                gram[b * r + a] = dot;
            }
        }
        for (0..r) |k| {
            const diag = gram[k * r + k];
            if (diag <= eps) continue;
            const gk = grad[0..n];
            @memcpy(gk, p_mat[k * n ..][0..n]);
            for (0..r) |j| {
                blas.vecAxpy(gk, -gram[k * r + j], h[j * n ..][0..n]);
            }
            blas.vecUpdateClamp(h[k * n ..][0..n], gk, 1.0 / diag, eps);
        }

        // 2. Update W^T (r x m): Q = H * V^T, G_H = H * H^T
        @memset(q_mat, 0.0);
        for (0..r) |k| {
            const qk = q_mat[k * m ..][0..m];
            const hk = h[k * n ..][0..n];
            for (0..n) |j| {
                const hkj = hk[j];
                if (hkj != 0.0) {
                    blas.vecAxpy(qk, hkj, v_t[j * m ..][0..m]);
                }
            }
        }
        for (0..r) |a| {
            for (a..r) |b| {
                const dot = blas.vecDot(h[a * n ..][0..n], h[b * n ..][0..n]);
                gram[a * r + b] = dot;
                gram[b * r + a] = dot;
            }
        }
        for (0..r) |k| {
            const diag = gram[k * r + k];
            if (diag <= eps) continue;
            const gk = grad[0..m];
            @memcpy(gk, q_mat[k * m ..][0..m]);
            for (0..r) |j| {
                blas.vecAxpy(gk, -gram[k * r + j], w_t[j * m ..][0..m]);
            }
            blas.vecUpdateClamp(w_t[k * m ..][0..m], gk, 1.0 / diag, eps);

            // Normalize w_k to unit L2 norm and absorb into h_k
            const wn = blas.vecNorm2(w_t[k * m ..][0..m]);
            if (wn > eps) {
                blas.vecScale(w_t[k * m ..][0..m], 1.0 / wn);
                blas.vecScale(h[k * n ..][0..n], wn);
            }
        }
    }

    const final_err = blas.frobeniusReconstructionError(v, w_t, h, m, n, r, scratch_row);
    const fsum = blas.vecSum(w_t) + blas.vecSum(h);
    return .{
        .init_err = init_err,
        .final_err = final_err,
        .rel_err = final_err / @max(v_norm, eps),
        .iters = max_iters,
        .factor_sum = fsum,
    };
}
