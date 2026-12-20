const std = @import("std");

pub const Matrix = struct {
    rows: usize,
    cols: usize,
    data: []f64,

    pub fn init(alloc: std.mem.Allocator, rows: usize, cols: usize) !Matrix {
        const data = try alloc.alloc(f64, rows * cols);
        @memset(data, 0.0);
        return .{ .rows = rows, .cols = cols, .data = data };
    }

    pub inline fn get(self: Matrix, r: usize, c: usize) f64 {
        return self.data[r * self.cols + c];
    }

    pub inline fn set(self: Matrix, r: usize, c: usize, val: f64) void {
        self.data[r * self.cols + c] = val;
    }

    pub fn fillZero(self: Matrix) void {
        @memset(self.data, 0.0);
    }

    pub fn copyFrom(self: Matrix, src: Matrix) void {
        @memcpy(self.data, src.data);
    }

    pub fn frobNorm(self: Matrix) f64 {
        var sum: f64 = 0.0;
        for (self.data) |v| {
            sum += v * v;
        }
        return @sqrt(sum);
    }

    pub fn infNorm(self: Matrix) f64 {
        var max_v: f64 = 0.0;
        for (self.data) |v| {
            const av = @abs(v);
            if (av > max_v) max_v = av;
        }
        return max_v;
    }

    /// Approximate spectral norm ||A||_2 via deterministic power iteration.
    pub fn spectralNorm(self: Matrix, work_u: []f64, work_v: []f64, iters: usize) f64 {
        const m = self.rows;
        const n = self.cols;
        var norm_v: f64 = 0.0;
        for (0..n) |j| {
            const val = 1.0 + 0.1 * @as(f64, @floatFromInt(j % 5));
            work_v[j] = val;
            norm_v += val * val;
        }
        norm_v = @sqrt(norm_v);
        if (norm_v == 0.0) return 0.0;
        for (0..n) |j| work_v[j] /= norm_v;

        var sigma: f64 = 0.0;
        for (0..iters) |_| {
            // u = A * v
            for (0..m) |i| {
                var acc: f64 = 0.0;
                const row_off = i * n;
                for (0..n) |j| {
                    acc += self.data[row_off + j] * work_v[j];
                }
                work_u[i] = acc;
            }
            var nu: f64 = 0.0;
            for (0..m) |i| nu += work_u[i] * work_u[i];
            nu = @sqrt(nu);
            if (nu == 0.0) return 0.0;
            for (0..m) |i| work_u[i] /= nu;

            // v = A^T * u
            @memset(work_v[0..n], 0.0);
            for (0..m) |i| {
                const ui = work_u[i];
                const row_off = i * n;
                for (0..n) |j| {
                    work_v[j] += self.data[row_off + j] * ui;
                }
            }
            var nv: f64 = 0.0;
            for (0..n) |j| nv += work_v[j] * work_v[j];
            nv = @sqrt(nv);
            sigma = nv;
            if (nv == 0.0) return 0.0;
            for (0..n) |j| work_v[j] /= nv;
        }
        return sigma;
    }

    /// Elementwise soft-thresholding: out = sign(in) * max(|in| - tau, 0)
    pub fn softThreshold(out: Matrix, src: Matrix, tau: f64) usize {
        var nnz: usize = 0;
        for (src.data, 0..) |v, idx| {
            if (v > tau) {
                out.data[idx] = v - tau;
                nnz += 1;
            } else if (v < -tau) {
                out.data[idx] = v + tau;
                nnz += 1;
            } else {
                out.data[idx] = 0.0;
            }
        }
        return nnz;
    }
};
