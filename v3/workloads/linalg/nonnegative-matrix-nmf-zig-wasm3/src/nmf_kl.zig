const std = @import("std");
const blas = @import("simd_blas.zig");

pub const KlStats = struct {
    init_kl: f64,
    final_kl: f64,
    mass_diff: f64,
    rel_frob: f64,
};

fn evalKlAndRatio(
    v: []const f64,
    w_t: []const f64,
    h: []const f64,
    ratio: []f64,
    m: usize,
    n: usize,
    r: usize,
    wh_row: []f64,
) struct { kl: f64, wh_sum: f64 } {
    const eps: f64 = 1e-12;
    var kl: f64 = 0.0;
    var wh_sum: f64 = 0.0;

    for (0..m) |i| {
        @memset(wh_row, 0.0);
        for (0..r) |k| {
            blas.vecAxpy(wh_row, w_t[k * m + i], h[k * n ..][0..n]);
        }
        const v_row = v[i * n ..][0..n];
        const r_row = ratio[i * n ..][0..n];
        for (0..n) |j| {
            const vij = v_row[j];
            const whij = @max(wh_row[j], eps);
            wh_sum += whij;
            r_row[j] = vij / whij;
            if (vij > eps) {
                kl += vij * @log(vij / whij) - vij + whij;
            } else {
                kl += whij;
            }
        }
    }
    return .{ .kl = kl, .wh_sum = wh_sum };
}

/// Lee-Seung Multiplicative Updates for Generalized KL-Divergence NMF.
pub fn runKlUpdates(
    allocator: std.mem.Allocator,
    v: []const f64,
    w_t: []f64,
    h: []f64,
    m: usize,
    n: usize,
    r: usize,
    max_iters: usize,
) !KlStats {
    const ratio = try allocator.alloc(f64, m * n);
    const wh_row = try allocator.alloc(f64, n);
    const num_h = try allocator.alloc(f64, n);
    const num_w = try allocator.alloc(f64, m);
    const eps: f64 = 1e-12;

    const v_sum = blas.vecSum(v);
    const v_norm = blas.vecNorm2(v);
    const init_eval = evalKlAndRatio(v, w_t, h, ratio, m, n, r, wh_row);

    for (0..max_iters) |_| {
        // 1. Update H using R = V / (W*H)
        _ = evalKlAndRatio(v, w_t, h, ratio, m, n, r, wh_row);
        for (0..r) |k| {
            const wk = w_t[k * m ..][0..m];
            const w_col_sum = @max(blas.vecSum(wk), eps);
            @memset(num_h, 0.0);
            for (0..m) |i| {
                const wik = wk[i];
                if (wik != 0.0) {
                    blas.vecAxpy(num_h, wik, ratio[i * n ..][0..n]);
                }
            }
            const hk = h[k * n ..][0..n];
            const inv_sum = 1.0 / w_col_sum;
            for (0..n) |j| {
                hk[j] = @max(eps, hk[j] * num_h[j] * inv_sum);
            }
        }

        // 2. Recompute R and update W^T
        _ = evalKlAndRatio(v, w_t, h, ratio, m, n, r, wh_row);
        for (0..r) |k| {
            const hk = h[k * n ..][0..n];
            const h_row_sum = @max(blas.vecSum(hk), eps);
            const inv_sum = 1.0 / h_row_sum;
            const wk = w_t[k * m ..][0..m];
            for (0..m) |i| {
                num_w[i] = blas.vecDot(ratio[i * n ..][0..n], hk);
                wk[i] = @max(eps, wk[i] * num_w[i] * inv_sum);
            }
        }
    }

    const final_eval = evalKlAndRatio(v, w_t, h, ratio, m, n, r, wh_row);
    const frob = blas.frobeniusReconstructionError(v, w_t, h, m, n, r, wh_row);
    return .{
        .init_kl = init_eval.kl,
        .final_kl = final_eval.kl,
        .mass_diff = @abs(final_eval.wh_sum - v_sum) / @max(v_sum, eps),
        .rel_frob = frob / @max(v_norm, eps),
    };
}
