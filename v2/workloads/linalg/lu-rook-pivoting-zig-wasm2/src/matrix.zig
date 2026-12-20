const std = @import("std");

pub const SplitMix64 = struct {
    state: u64,

    pub fn init(seed: u64) SplitMix64 {
        return .{ .state = seed };
    }

    pub fn next(self: *SplitMix64) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn nextUnit(self: *SplitMix64) f64 {
        const u = self.next() >> 11;
        return @as(f64, @floatFromInt(u)) * (1.0 / 9007199254740992.0);
    }

    pub fn nextSigned(self: *SplitMix64) f64 {
        return 2.0 * self.nextUnit() - 1.0;
    }
};

pub const DenseMatrix = struct {
    n: usize,
    data: []f64,

    pub fn alloc(allocator: std.mem.Allocator, n: usize) !DenseMatrix {
        const data = try allocator.alloc(f64, n * n);
        return .{ .n = n, .data = data };
    }

    pub inline fn get(self: DenseMatrix, r: usize, c: usize) f64 {
        return self.data[r * self.n + c];
    }

    pub inline fn set(self: *DenseMatrix, r: usize, c: usize, v: f64) void {
        self.data[r * self.n + c] = v;
    }

    pub fn copyFrom(self: *DenseMatrix, src: DenseMatrix) void {
        for (self.data, src.data) |*dst, s| {
            dst.* = s;
        }
    }

    pub fn maxAbs(self: DenseMatrix) f64 {
        var m: f64 = 0.0;
        for (self.data) |v| {
            const a = @abs(v);
            if (a > m) m = a;
        }
        return m;
    }

    pub fn frobNorm(self: DenseMatrix) f64 {
        var s: f64 = 0.0;
        for (self.data) |v| {
            s += v * v;
        }
        return std.math.sqrt(s);
    }

    pub fn matVec(self: DenseMatrix, x: []const f64, y: []f64) void {
        const n = self.n;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            var sum: f64 = 0.0;
            const row = self.data[i * n .. (i + 1) * n];
            var j: usize = 0;
            while (j < n) : (j += 1) {
                sum += row[j] * x[j];
            }
            y[i] = sum;
        }
    }
};

pub fn mix64(h: u64, v: u64) u64 {
    var x = h ^ (v +% 0x9e3779b97f4a7c15);
    x = (x ^ (x >> 30)) *% 0xbf58476d1ce4e5b9;
    x = (x ^ (x >> 27)) *% 0x94d049bb133111eb;
    return x ^ (x >> 31);
}

pub fn quantizeHash(h: u64, val: f64, scale: f64) u64 {
    const clean = if (val == 0.0) 0.0 else val;
    const scaled = clean * scale;
    const clamped = std.math.clamp(scaled, -9.0e15, 9.0e15);
    const q: i64 = @intFromFloat(@round(clamped));
    return mix64(h, @bitCast(q));
}

pub fn buildWrightGrowthMatrix(a: *DenseMatrix, rng: *SplitMix64) void {
    // Pathological matrix for partial pivoting (Wright / Wilkinson-like) with tiny perturbation
    // so rook pivoting avoids 2^(n-1) element growth.
    const n = a.n;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        var j: usize = 0;
        while (j < n) : (j += 1) {
            var v: f64 = 0.0;
            if (j == n - 1) {
                v = 1.0 + 0.02 * rng.nextSigned();
            } else if (i == j) {
                v = 1.0;
            } else if (i > j) {
                v = -1.0 + 1.0e-4 * rng.nextSigned();
            } else {
                v = 1.0e-5 * rng.nextSigned();
            }
            a.set(i, j, v);
        }
    }
}

pub fn buildNearSingularRankDeficient(a: *DenseMatrix, rng: *SplitMix64, eps: f64) void {
    // Low-rank outer product sum of rank (n - 4) plus eps * random perturbation
    const n = a.n;
    for (a.data) |*v| v.* = 0.0;

    const r_rank = n - 4;
    var k: usize = 0;
    while (k < r_rank) : (k += 1) {
        var u: [64]f64 = undefined;
        var v: [64]f64 = undefined;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            u[i] = rng.nextSigned();
            v[i] = rng.nextSigned();
        }
        const weight = 1.0 / (1.0 + 0.15 * @as(f64, @floatFromInt(k)));
        i = 0;
        while (i < n) : (i += 1) {
            var j: usize = 0;
            while (j < n) : (j += 1) {
                const cur = a.get(i, j);
                a.set(i, j, cur + weight * u[i] * v[j]);
            }
        }
    }

    var i: usize = 0;
    while (i < n) : (i += 1) {
        var j: usize = 0;
        while (j < n) : (j += 1) {
            a.set(i, j, a.get(i, j) + eps * rng.nextSigned());
        }
    }
}

pub fn buildGradedVandermonde(a: *DenseMatrix, rng: *SplitMix64) void {
    // Shifted Chebyshev-node Vandermonde-like graded system with column scaling
    const n = a.n;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const t = -0.95 + 1.9 * (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n - 1)));
        var pow_t: f64 = 1.0;
        var j: usize = 0;
        while (j < n) : (j += 1) {
            const col_scale = 1.0 / (1.0 + 0.08 * @as(f64, @floatFromInt(j)));
            const jitter = 1.0e-7 * rng.nextSigned();
            a.set(i, j, pow_t * col_scale + jitter);
            pow_t *= t * 0.88;
        }
    }
}

pub fn buildSaddlePointKKT(a: *DenseMatrix, rng: *SplitMix64) void {
    // Indefinite 2x2 block KKT matrix [H, B^T; B, -delta*I] with zero-heavy lower-right block
    const n = a.n;
    const m1 = (n * 2) / 3;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        var j: usize = 0;
        while (j < n) : (j += 1) {
            a.set(i, j, 0.0);
        }
    }

    i = 0;
    while (i < m1) : (i += 1) {
        var j: usize = i;
        while (j < m1) : (j += 1) {
            const val = if (i == j)
                4.0 + 0.1 * @as(f64, @floatFromInt(i))
            else
                0.08 * rng.nextSigned();
            a.set(i, j, val);
            a.set(j, i, val);
        }
    }

    i = m1;
    while (i < n) : (i += 1) {
        var j: usize = 0;
        while (j < m1) : (j += 1) {
            const val = if ((i + j) % 3 == 0) 0.75 * rng.nextSigned() else 0.0;
            a.set(i, j, val);
            a.set(j, i, val);
        }
        a.set(i, i, -1.0e-6 * (1.0 + @as(f64, @floatFromInt(i - m1))));
    }
}
