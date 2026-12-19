const std = @import("std");

pub const Vec4 = @Vector(4, f32);

pub const Rng = struct {
    state: u64,

    pub fn init(seed: u64) Rng {
        return .{ .state = seed };
    }

    pub fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9E3779B97F4A7C15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
        z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
        return z ^ (z >> 31);
    }

    pub fn nextF32(self: *Rng) f32 {
        const u = self.nextU64() >> 40;
        return @as(f32, @floatFromInt(u)) / 16777216.0;
    }

    pub fn nextSigned(self: *Rng, scale: f32) f32 {
        return (self.nextF32() - 0.5) * 2.0 * scale;
    }
};

pub fn dotSimd(a: []const f32, b: []const f32) f32 {
    var acc: Vec4 = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= a.len) : (i += 4) {
        const va: Vec4 = a[i..][0..4].*;
        const vb: Vec4 = b[i..][0..4].*;
        acc = @mulAdd(Vec4, va, vb, acc);
    }
    var sum: f32 = acc[0] + acc[1] + acc[2] + acc[3];
    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

/// C = alpha * A * B + beta * C, where A is [M x K], B is [K x N], C is [M x N] row-major
pub fn gemmNN(
    a: []const f32,
    b: []const f32,
    c: []f32,
    m: usize,
    k: usize,
    n: usize,
    alpha: f32,
    beta: f32,
) void {
    for (0..m) |i| {
        const c_row = c[i * n .. (i + 1) * n];
        if (beta == 0.0) {
            @memset(c_row, 0.0);
        } else if (beta != 1.0) {
            const vb: Vec4 = @splat(beta);
            var j: usize = 0;
            while (j + 4 <= n) : (j += 4) {
                const vc: Vec4 = c_row[j..][0..4].*;
                c_row[j..][0..4].* = vc * vb;
            }
            while (j < n) : (j += 1) c_row[j] *= beta;
        }

        const a_row = a[i * k .. (i + 1) * k];
        for (0..k) |kk| {
            const av = alpha * a_row[kk];
            const va: Vec4 = @splat(av);
            const b_row = b[kk * n .. (kk + 1) * n];
            var j: usize = 0;
            while (j + 4 <= n) : (j += 4) {
                const vb: Vec4 = b_row[j..][0..4].*;
                const vc: Vec4 = c_row[j..][0..4].*;
                c_row[j..][0..4].* = @mulAdd(Vec4, va, vb, vc);
            }
            while (j < n) : (j += 1) {
                c_row[j] += av * b_row[j];
            }
        }
    }
}

/// C = A * A^T, where A is [M x K], C is symmetric [M x M]
pub fn gramAAT(a: []const f32, c: []f32, m: usize, k: usize) void {
    for (0..m) |i| {
        const row_i = a[i * k .. (i + 1) * k];
        for (i..m) |j| {
            const row_j = a[j * k .. (j + 1) * k];
            const d = dotSimd(row_i, row_j);
            c[i * m + j] = d;
            c[j * m + i] = d;
        }
    }
}

/// C = A^T * B, where A is [M x K], B is [M x N], C is [K x N]
pub fn gemmTN(a: []const f32, b: []const f32, c: []f32, m: usize, k: usize, n: usize) void {
    @memset(c[0 .. k * n], 0.0);
    for (0..m) |i| {
        const a_row = a[i * k .. (i + 1) * k];
        const b_row = b[i * n .. (i + 1) * n];
        for (0..k) |kk| {
            const va: Vec4 = @splat(a_row[kk]);
            const c_row = c[kk * n .. (kk + 1) * n];
            var j: usize = 0;
            while (j + 4 <= n) : (j += 4) {
                const vb: Vec4 = b_row[j..][0..4].*;
                const vc: Vec4 = c_row[j..][0..4].*;
                c_row[j..][0..4].* = @mulAdd(Vec4, va, vb, vc);
            }
            while (j < n) : (j += 1) {
                c_row[j] += a_row[kk] * b_row[j];
            }
        }
    }
}

pub fn frobeniusNorm(x: []const f32) f32 {
    var acc: Vec4 = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= x.len) : (i += 4) {
        const vx: Vec4 = x[i..][0..4].*;
        acc = @mulAdd(Vec4, vx, vx, acc);
    }
    var sum: f32 = acc[0] + acc[1] + acc[2] + acc[3];
    while (i < x.len) : (i += 1) {
        sum += x[i] * x[i];
    }
    return @sqrt(sum);
}

pub fn transpose(src: []const f32, dst: []f32, rows: usize, cols: usize) void {
    for (0..rows) |r| {
        for (0..cols) |c| {
            dst[c * rows + r] = src[r * cols + c];
        }
    }
}

pub fn orthogonalityError(o: []const f32, gram_buf: []f32, rows: usize, cols: usize) f32 {
    // Check ||O * O^T - I||_F when rows <= cols, else ||O^T * O - I||_F
    if (rows <= cols) {
        gramAAT(o, gram_buf, rows, cols);
        var sq: f32 = 0.0;
        for (0..rows) |i| {
            for (0..rows) |j| {
                const target: f32 = if (i == j) 1.0 else 0.0;
                const d = gram_buf[i * rows + j] - target;
                sq += d * d;
            }
        }
        return @sqrt(sq);
    } else {
        gemmTN(o, o, gram_buf, rows, cols, cols);
        var sq: f32 = 0.0;
        for (0..cols) |i| {
            for (0..cols) |j| {
                const target: f32 = if (i == j) 1.0 else 0.0;
                const d = gram_buf[i * cols + j] - target;
                sq += d * d;
            }
        }
        return @sqrt(sq);
    }
}
