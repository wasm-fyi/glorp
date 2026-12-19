//! Tensor-Train (TT / Matrix Product State) decomposition, contraction, inner product, and QR-SVD rounding.

const std = @import("std");
const tensor = @import("tensor.zig");
const svd = @import("svd.zig");
const simd = @import("simd_ops.zig");

pub const MAX_DIMS = tensor.MAX_DIMS;

/// 3-way TT core G_k of shape (r_left, n_k, r_right) stored row-major:
/// index(a, i, b) = (a * n_k + i) * r_right + b.
pub const TtCore = struct {
    r_left: usize,
    n_k: usize,
    r_right: usize,
    data: []f64,
};

pub const TensorTrain = struct {
    ndim: usize,
    dims: [MAX_DIMS]usize,
    ranks: [MAX_DIMS + 1]usize,
    cores: [MAX_DIMS]TtCore,

    pub fn compressionRatio(self: TensorTrain) f64 {
        var full: usize = 1;
        var tt_params: usize = 0;
        for (0..self.ndim) |k| {
            full *= self.dims[k];
            tt_params += self.cores[k].data.len;
        }
        return @as(f64, @floatFromInt(full)) / @as(f64, @floatFromInt(tt_params));
    }
};

/// Oseledets (2011) TT-SVD algorithm decomposing dense tensor A into a chain of 3D cores.
pub fn ttSvd(
    alloc: std.mem.Allocator,
    src: tensor.DenseTensor,
    rel_eps: f64,
    max_rank: usize,
) TensorTrain {
    const d = src.ndim;
    const norm_a = src.normF();
    const delta = (rel_eps / @sqrt(@as(f64, @floatFromInt(d - 1)))) * norm_a;
    const delta_sq = delta * delta;

    var tt: TensorTrain = undefined;
    tt.ndim = d;
    tt.dims = src.dims;
    @memset(&tt.ranks, 1);

    var c_cols: usize = src.numel();
    var c_buf = alloc.alloc(f64, c_cols) catch unreachable;
    @memcpy(c_buf, src.data);

    var r_prev: usize = 1;
    for (0..d - 1) |k| {
        const n_k = src.dims[k];
        const m_cur = r_prev * n_k;
        const n_cur = c_cols / n_k;
        const svd_k = @min(m_cur, n_cur);

        const u = alloc.alloc(f64, m_cur * svd_k) catch unreachable;
        const sigma = alloc.alloc(f64, svd_k) catch unreachable;
        const vt = alloc.alloc(f64, svd_k * n_cur) catch unreachable;

        svd.thinSvdRowMajor(alloc, c_buf[0 .. m_cur * n_cur], m_cur, n_cur, u, sigma, vt);

        // Delta-truncation rule: find smallest r_k >= 1 s.t. sum_{j >= r_k} sigma_j^2 <= delta^2
        var tail_sq: f64 = 0.0;
        var r_k: usize = svd_k;
        var j: usize = svd_k;
        while (j > 1) {
            j -= 1;
            const s2 = sigma[j] * sigma[j];
            if (tail_sq + s2 <= delta_sq) {
                tail_sq += s2;
                r_k = j;
            } else {
                break;
            }
        }
        if (r_k > max_rank) r_k = max_rank;
        if (r_k == 0) r_k = 1;

        // Core G_k has shape (r_prev, n_k, r_k) = first r_k columns of U (m_cur x r_k)
        const core_data = alloc.alloc(f64, m_cur * r_k) catch unreachable;
        for (0..m_cur) |row| {
            @memcpy(core_data[row * r_k ..][0..r_k], u[row * svd_k ..][0..r_k]);
        }
        tt.cores[k] = .{
            .r_left = r_prev,
            .n_k = n_k,
            .r_right = r_k,
            .data = core_data,
        };
        tt.ranks[k + 1] = r_k;

        // Next matrix C = diag(sigma[0..r_k]) * V^T[0..r_k, 0..n_cur]
        const next_buf = alloc.alloc(f64, r_k * n_cur) catch unreachable;
        for (0..r_k) |row| {
            @memcpy(next_buf[row * n_cur ..][0..n_cur], vt[row * n_cur ..][0..n_cur]);
            simd.scaleSlice(next_buf[row * n_cur ..][0..n_cur], sigma[row]);
        }
        alloc.free(u);
        alloc.free(sigma);
        alloc.free(vt);
        alloc.free(c_buf);

        c_buf = next_buf;
        c_cols = n_cur;
        r_prev = r_k;
    }

    // Final core G_{d-1} of shape (r_prev, n_{d-1}, 1)
    const last_n = src.dims[d - 1];
    const last_data = alloc.alloc(f64, r_prev * last_n) catch unreachable;
    @memcpy(last_data, c_buf[0 .. r_prev * last_n]);
    alloc.free(c_buf);

    tt.cores[d - 1] = .{
        .r_left = r_prev,
        .n_k = last_n,
        .r_right = 1,
        .data = last_data,
    };
    tt.ranks[d] = 1;

    return tt;
}

/// Contracts all TT cores back into a full dense tensor for exact reconstruction verification.
pub fn reconstructFull(alloc: std.mem.Allocator, tt: TensorTrain) tensor.DenseTensor {
    var cur = alloc.alloc(f64, tt.cores[0].data.len) catch unreachable;
    @memcpy(cur, tt.cores[0].data);
    var cur_rows = tt.cores[0].n_k;
    var cur_rank = tt.cores[0].r_right;

    for (1..tt.ndim) |k| {
        const core = tt.cores[k];
        const next_rows = cur_rows * core.n_k;
        const next_rank = core.r_right;
        const next = alloc.alloc(f64, next_rows * next_rank) catch unreachable;
        @memset(next, 0.0);

        // Contract (cur_rows x cur_rank) * (cur_rank x (core.n_k * next_rank))
        const core_cols = core.n_k * next_rank;
        for (0..cur_rows) |i| {
            for (0..cur_rank) |a| {
                const scale = cur[i * cur_rank + a];
                const core_row = core.data[a * core_cols ..][0..core_cols];
                const dst_row = next[i * core_cols ..][0..core_cols];
                for (0..core_cols) |c| {
                    dst_row[c] += scale * core_row[c];
                }
            }
        }
        alloc.free(cur);
        cur = next;
        cur_rows = next_rows;
        cur_rank = next_rank;
    }

    return .{ .dims = tt.dims, .ndim = tt.ndim, .data = cur };
}

/// Computes <X, Y> directly in Tensor-Train format in O(d * n * r^3) without unfolding.
pub fn ttInnerProduct(alloc: std.mem.Allocator, x: TensorTrain, y: TensorTrain) f64 {
    var v = alloc.alloc(f64, 1) catch unreachable;
    v[0] = 1.0;
    var rx_prev: usize = 1;
    var ry_prev: usize = 1;

    for (0..x.ndim) |k| {
        const cx = x.cores[k];
        const cy = y.cores[k];
        const n_k = cx.n_k;
        const rx_next = cx.r_right;
        const ry_next = cy.r_right;

        // First contract v(ax, ay) with cx(ax, i, bx) -> w(ay, i, bx)
        const w = alloc.alloc(f64, ry_prev * n_k * rx_next) catch unreachable;
        @memset(w, 0.0);
        for (0..axLimit(rx_prev)) |ax| {
            for (0..ry_prev) |ay| {
                const v_val = v[ax * ry_prev + ay];
                for (0..n_k) |i| {
                    for (0..rx_next) |bx| {
                        const cx_val = cx.data[(ax * n_k + i) * rx_next + bx];
                        w[(ay * n_k + i) * rx_next + bx] += v_val * cx_val;
                    }
                }
            }
        }

        // Contract w(ay, i, bx) with cy(ay, i, by) -> v_next(bx, by)
        const v_next = alloc.alloc(f64, rx_next * ry_next) catch unreachable;
        @memset(v_next, 0.0);
        for (0..ry_prev) |ay| {
            for (0..n_k) |i| {
                for (0..bxLimit(rx_next)) |bx| {
                    const w_val = w[(ay * n_k + i) * rx_next + bx];
                    for (0..ry_next) |by| {
                        const cy_val = cy.data[(ay * n_k + i) * ry_next + by];
                        v_next[bx * ry_next + by] += w_val * cy_val;
                    }
                }
            }
        }

        alloc.free(w);
        alloc.free(v);
        v = v_next;
        rx_prev = rx_next;
        ry_prev = ry_next;
    }

    const res = v[0];
    alloc.free(v);
    return res;
}

inline fn axLimit(v: usize) usize {
    return v;
}

inline fn bxLimit(v: usize) usize {
    return v;
}

/// Forms Z = alpha * X + beta * Y in exact TT format (ranks add: r_Z = r_X + r_Y).
pub fn ttLinearComb(
    alloc: std.mem.Allocator,
    alpha: f64,
    x: TensorTrain,
    beta: f64,
    y: TensorTrain,
) TensorTrain {
    const d = x.ndim;
    var z: TensorTrain = undefined;
    z.ndim = d;
    z.dims = x.dims;
    @memset(&z.ranks, 1);

    for (0..d) |k| {
        const cx = x.cores[k];
        const cy = y.cores[k];
        const n_k = cx.n_k;
        const rl = if (k == 0) 1 else cx.r_left + cy.r_left;
        const rr = if (k + 1 == d) 1 else cx.r_right + cy.r_right;
        const data = alloc.alloc(f64, rl * n_k * rr) catch unreachable;
        @memset(data, 0.0);

        const sx = if (k == 0) alpha else 1.0;
        const sy = if (k == 0) beta else 1.0;

        for (0..cx.r_left) |ax| {
            for (0..n_k) |i| {
                for (0..cx.r_right) |bx| {
                    data[(ax * n_k + i) * rr + bx] = sx * cx.data[(ax * n_k + i) * cx.r_right + bx];
                }
            }
        }
        const row_off = if (k == 0) 0 else cx.r_left;
        const col_off = if (k + 1 == d) 0 else cx.r_right;
        for (0..cy.r_left) |ay| {
            for (0..n_k) |i| {
                for (0..cy.r_right) |by| {
                    data[((row_off + ay) * n_k + i) * rr + (col_off + by)] +=
                        sy * cy.data[(ay * n_k + i) * cy.r_right + by];
                }
            }
        }

        z.cores[k] = .{ .r_left = rl, .n_k = n_k, .r_right = rr, .data = data };
        z.ranks[k + 1] = rr;
    }
    return z;
}

/// TT-rounding (Oseledets Algorithm 2): left-to-right QR orthogonalization sweep
/// followed by right-to-left SVD truncation sweep.
pub fn ttRound(
    alloc: std.mem.Allocator,
    src: TensorTrain,
    rel_eps: f64,
    max_rank: usize,
) TensorTrain {
    const d = src.ndim;
    var tt: TensorTrain = undefined;
    tt.ndim = d;
    tt.dims = src.dims;
    @memset(&tt.ranks, 1);

    // Clone cores into working array
    for (0..d) |k| {
        const c = src.cores[k];
        const buf = alloc.alloc(f64, c.data.len) catch unreachable;
        @memcpy(buf, c.data);
        tt.cores[k] = .{ .r_left = c.r_left, .n_k = c.n_k, .r_right = c.r_right, .data = buf };
        tt.ranks[k + 1] = c.r_right;
    }

    // 1. Left-to-right QR orthogonalization sweep
    for (0..d - 1) |k| {
        const c = tt.cores[k];
        const m = c.r_left * c.n_k;
        const n = c.r_right;
        const q_cols = @min(m, n);

        const q = alloc.alloc(f64, m * q_cols) catch unreachable;
        const r = alloc.alloc(f64, q_cols * n) catch unreachable;
        svd.thinQrRowMajor(alloc, c.data, m, n, q, r);

        alloc.free(c.data);
        tt.cores[k] = .{ .r_left = c.r_left, .n_k = c.n_k, .r_right = q_cols, .data = q };
        tt.ranks[k + 1] = q_cols;

        // Absorb R (q_cols x n) into next core G_{k+1} (n x (n_{k+1} * r_{k+1}))
        const next = tt.cores[k + 1];
        const next_cols = next.n_k * next.r_right;
        const updated = alloc.alloc(f64, q_cols * next_cols) catch unreachable;
        @memset(updated, 0.0);
        for (0..q_cols) |i| {
            for (0..n) |p| {
                const rip = r[i * n + p];
                for (0..next_cols) |j| {
                    updated[i * next_cols + j] += rip * next.data[p * next_cols + j];
                }
            }
        }
        alloc.free(next.data);
        tt.cores[k + 1] = .{ .r_left = q_cols, .n_k = next.n_k, .r_right = next.r_right, .data = updated };
        alloc.free(r);
    }

    // Compute TT norm from last core (since cores 0..d-2 are left-orthogonal)
    const norm_tt = @sqrt(simd.norm2Sq(tt.cores[d - 1].data));
    const delta = (rel_eps / @sqrt(@as(f64, @floatFromInt(d - 1)))) * norm_tt;
    const delta_sq = delta * delta;

    // 2. Right-to-left SVD truncation sweep
    var k = d - 1;
    while (k > 0) : (k -= 1) {
        const c = tt.cores[k];
        const m = c.r_left;
        const n = c.n_k * c.r_right;
        const svd_k = @min(m, n);

        const u = alloc.alloc(f64, m * svd_k) catch unreachable;
        const sigma = alloc.alloc(f64, svd_k) catch unreachable;
        const vt = alloc.alloc(f64, svd_k * n) catch unreachable;
        svd.thinSvdRowMajor(alloc, c.data, m, n, u, sigma, vt);

        var tail_sq: f64 = 0.0;
        var r_new: usize = svd_k;
        var j: usize = svd_k;
        while (j > 1) {
            j -= 1;
            const s2 = sigma[j] * sigma[j];
            if (tail_sq + s2 <= delta_sq) {
                tail_sq += s2;
                r_new = j;
            } else {
                break;
            }
        }
        if (r_new > max_rank) r_new = max_rank;
        if (r_new == 0) r_new = 1;

        // New core G_k = V^T[0..r_new, 0..n]
        const new_core = alloc.alloc(f64, r_new * n) catch unreachable;
        @memcpy(new_core, vt[0 .. r_new * n]);
        alloc.free(c.data);
        tt.cores[k] = .{ .r_left = r_new, .n_k = c.n_k, .r_right = c.r_right, .data = new_core };
        tt.ranks[k] = r_new;

        // Absorb U[:, 0..r_new] * diag(sigma[0..r_new]) into G_{k-1} ((r_{k-2}*n_{k-1}) x m)
        const prev = tt.cores[k - 1];
        const prev_rows = prev.r_left * prev.n_k;
        const prev_updated = alloc.alloc(f64, prev_rows * r_new) catch unreachable;
        @memset(prev_updated, 0.0);
        for (0..prev_rows) |i| {
            for (0..m) |p| {
                const gval = prev.data[i * m + p];
                for (0..r_new) |col| {
                    prev_updated[i * r_new + col] += gval * u[p * svd_k + col] * sigma[col];
                }
            }
        }
        alloc.free(prev.data);
        tt.cores[k - 1] = .{ .r_left = prev.r_left, .n_k = prev.n_k, .r_right = r_new, .data = prev_updated };

        alloc.free(u);
        alloc.free(sigma);
        alloc.free(vt);
    }

    return tt;
}
