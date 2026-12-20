const std = @import("std");
const mat = @import("matrix.zig");

pub const SvdWorkspace = struct {
    u: mat.Matrix,
    v: mat.Matrix,
    sigma: []f64,
    max_m: usize,
    max_n: usize,

    pub fn init(alloc: std.mem.Allocator, max_m: usize, max_n: usize) !SvdWorkspace {
        const tall = @max(max_m, max_n);
        const wide = @min(max_m, max_n);
        return .{
            .u = try mat.Matrix.init(alloc, tall, wide),
            .v = try mat.Matrix.init(alloc, wide, wide),
            .sigma = try alloc.alloc(f64, wide),
            .max_m = tall,
            .max_n = wide,
        };
    }

    /// Singular Value Thresholding: out = D_tau(src) = U * shrink(Sigma, tau) * V^T
    /// Uses one-sided Jacobi SVD on src (transposing logically if rows < cols).
    /// Returns the numerical rank (number of singular values strictly above tau).
    pub fn svt(self: *SvdWorkspace, out: mat.Matrix, src: mat.Matrix, tau: f64) usize {
        const transposed = src.rows < src.cols;
        const m = if (transposed) src.cols else src.rows;
        const n = if (transposed) src.rows else src.cols;

        // Load U <- src (or src^T), m >= n
        const u_data = self.u.data;
        if (!transposed) {
            for (0..m) |i| {
                for (0..n) |j| {
                    u_data[i * n + j] = src.data[i * src.cols + j];
                }
            }
        } else {
            for (0..m) |i| {
                for (0..n) |j| {
                    u_data[i * n + j] = src.data[j * src.cols + i];
                }
            }
        }

        // Initialize V <- I_n
        const v_data = self.v.data;
        @memset(v_data[0 .. n * n], 0.0);
        for (0..n) |j| {
            v_data[j * n + j] = 1.0;
        }

        // One-sided Jacobi orthogonalization sweeps
        const max_sweeps: usize = 18;
        const eps: f64 = 1e-12;
        var sweep: usize = 0;
        while (sweep < max_sweeps) : (sweep += 1) {
            var converged = true;
            var p: usize = 0;
            while (p + 1 < n) : (p += 1) {
                var q: usize = p + 1;
                while (q < n) : (q += 1) {
                    var app: f64 = 0.0;
                    var aqq: f64 = 0.0;
                    var apq: f64 = 0.0;
                    for (0..m) |i| {
                        const row_off = i * n;
                        const up = u_data[row_off + p];
                        const uq = u_data[row_off + q];
                        app += up * up;
                        aqq += uq * uq;
                        apq += up * uq;
                    }
                    const thresh = eps * @sqrt(app * aqq);
                    if (@abs(apq) <= thresh or (app == 0.0 and aqq == 0.0)) continue;
                    converged = false;

                    const zeta = (aqq - app) / (2.0 * apq);
                    const t = if (zeta >= 0.0)
                        1.0 / (zeta + @sqrt(1.0 + zeta * zeta))
                    else
                        -1.0 / (-zeta + @sqrt(1.0 + zeta * zeta));
                    const c = 1.0 / @sqrt(1.0 + t * t);
                    const s = c * t;

                    // Rotate columns p, q of U
                    for (0..m) |i| {
                        const row_off = i * n;
                        const up = u_data[row_off + p];
                        const uq = u_data[row_off + q];
                        u_data[row_off + p] = c * up - s * uq;
                        u_data[row_off + q] = s * up + c * uq;
                    }
                    // Rotate columns p, q of V
                    for (0..n) |i| {
                        const row_off = i * n;
                        const vp = v_data[row_off + p];
                        const vq = v_data[row_off + q];
                        v_data[row_off + p] = c * vp - s * vq;
                        v_data[row_off + q] = s * vp + c * vq;
                    }
                }
            }
            if (converged) break;
        }

        // Compute singular values and shrunk weights: w_j = (sigma_j - tau) / sigma_j
        var rank: usize = 0;
        for (0..n) |j| {
            var norm2: f64 = 0.0;
            for (0..m) |i| {
                const val = u_data[i * n + j];
                norm2 += val * val;
            }
            const sig = @sqrt(norm2);
            self.sigma[j] = sig;
            if (sig > tau) {
                rank += 1;
            }
        }

        // Reconstruct out = sum_{sigma_j > tau} ((sigma_j - tau) / sigma_j) * u_col_j * v_col_j^T
        out.fillZero();
        for (0..n) |j| {
            const sig = self.sigma[j];
            if (sig <= tau) continue;
            const scale = (sig - tau) / sig;
            if (!transposed) {
                for (0..m) |i| {
                    const ui = u_data[i * n + j] * scale;
                    const out_row = i * out.cols;
                    for (0..n) |k| {
                        out.data[out_row + k] += ui * v_data[k * n + j];
                    }
                }
            } else {
                // out[k, i] += scale * u[i, j] * v[k, j]
                for (0..n) |k| {
                    const vk = v_data[k * n + j] * scale;
                    const out_row = k * out.cols;
                    for (0..m) |i| {
                        out.data[out_row + i] += vk * u_data[i * n + j];
                    }
                }
            }
        }
        return rank;
    }
};
