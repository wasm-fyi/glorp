const std = @import("std");

pub const DIM: usize = 32;
pub const Vec4f = @Vector(4, f32);

pub const Rng = struct {
    state: u64,

    pub fn init(seed: u64) Rng {
        return .{ .state = seed };
    }

    pub inline fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    /// Deterministic uniform float in [-1.0, +1.0) with exact 16-bit granularity.
    pub inline fn nextSymF32(self: *Rng) f32 {
        const u: u32 = @truncate(self.nextU64() >> 48);
        return (@as(f32, @floatFromInt(u)) * (1.0 / 32768.0)) - 1.0;
    }

    /// Irwin-Hall approximate Gaussian N(0, 1) via sum of 4 uniforms (fast, no transcendental drift).
    pub inline fn nextNormal(self: *Rng) f32 {
        const s = self.nextSymF32() + self.nextSymF32() + self.nextSymF32() + self.nextSymF32();
        return s * 0.8660254;
    }
};

pub const Dataset = struct {
    n: usize,
    q: usize,
    base: []f32, // n * DIM
    queries: []f32, // q * DIM
    centroid: [DIM]f32,

    pub inline fn baseVec(self: *const Dataset, id: usize) *const [DIM]f32 {
        return @ptrCast(self.base[id * DIM ..][0..DIM]);
    }

    pub inline fn queryVec(self: *const Dataset, qid: usize) *const [DIM]f32 {
        return @ptrCast(self.queries[qid * DIM ..][0..DIM]);
    }
};

/// Dual-accumulator SIMD128 squared L2 distance over 32-dim float32 vectors.
pub inline fn l2DistSq(a: *const [DIM]f32, b: *const [DIM]f32) f32 {
    var acc0: Vec4f = @splat(0.0);
    var acc1: Vec4f = @splat(0.0);

    inline for (0..4) |blk| {
        const off0 = blk * 8;
        const off1 = off0 + 4;
        const va0: Vec4f = a[off0..][0..4].*;
        const vb0: Vec4f = b[off0..][0..4].*;
        const d0 = va0 - vb0;
        acc0 += d0 * d0;

        const va1: Vec4f = a[off1..][0..4].*;
        const vb1: Vec4f = b[off1..][0..4].*;
        const d1 = va1 - vb1;
        acc1 += d1 * d1;
    }

    const sum = acc0 + acc1;
    return (sum[0] + sum[1]) + (sum[2] + sum[3]);
}

/// Generate a clustered Gaussian-mixture vector dataset with 16 cluster centroids
/// and anisotropic spreads so the graph topology exhibits realistic manifold structure.
pub fn generateDataset(allocator: std.mem.Allocator, n: usize, q: usize, seed: u64) !Dataset {
    var rng = Rng.init(seed);
    const num_clusters: usize = 16;

    var centers: [num_clusters][DIM]f32 = undefined;
    var scales: [num_clusters]f32 = undefined;

    for (0..num_clusters) |c| {
        scales[c] = 0.28 + 0.03 * @as(f32, @floatFromInt(c % 5));
        for (0..DIM) |d| {
            centers[c][d] = rng.nextSymF32() * 3.5;
        }
    }

    const base = try allocator.alloc(f32, n * DIM);
    const queries = try allocator.alloc(f32, q * DIM);

    var centroid: [DIM]f32 = @splat(0.0);

    for (0..n) |i| {
        const c = @as(usize, @intCast(rng.nextU64() % num_clusters));
        const sc = scales[c];
        const dst = base[i * DIM ..][0..DIM];
        for (0..DIM) |d| {
            const val = centers[c][d] + rng.nextNormal() * sc;
            dst[d] = val;
            centroid[d] += val;
        }
    }

    const inv_n = 1.0 / @as(f32, @floatFromInt(n));
    for (0..DIM) |d| {
        centroid[d] *= inv_n;
    }

    // Generate queries as perturbed samples near base clusters (realistic ANN workload)
    for (0..q) |qi| {
        const anchor = @as(usize, @intCast(rng.nextU64() % n));
        const src = base[anchor * DIM ..][0..DIM];
        const dst = queries[qi * DIM ..][0..DIM];
        for (0..DIM) |d| {
            dst[d] = src[d] + rng.nextNormal() * 0.22;
        }
    }

    return .{
        .n = n,
        .q = q,
        .base = base,
        .queries = queries,
        .centroid = centroid,
    };
}

pub const Neighbor = struct {
    id: u32,
    dist: f32,

    pub fn lessThan(_: void, a: Neighbor, b: Neighbor) bool {
        if (a.dist != b.dist) return a.dist < b.dist;
        return a.id < b.id;
    }
};

/// Exact brute-force top-K L2 nearest neighbors for ground-truth Recall@K evaluation.
pub fn bruteForceTopK(
    ds: *const Dataset,
    query: *const [DIM]f32,
    out: []Neighbor,
) void {
    const k = out.len;
    var count: usize = 0;

    for (0..ds.n) |i| {
        const d = l2DistSq(query, ds.baseVec(i));
        const cand = Neighbor{ .id = @intCast(i), .dist = d };

        if (count < k) {
            out[count] = cand;
            count += 1;
            var j = count - 1;
            while (j > 0 and Neighbor.lessThan({}, out[j], out[j - 1])) : (j -= 1) {
                const tmp = out[j];
                out[j] = out[j - 1];
                out[j - 1] = tmp;
            }
        } else if (Neighbor.lessThan({}, cand, out[k - 1])) {
            out[k - 1] = cand;
            var j = k - 1;
            while (j > 0 and Neighbor.lessThan({}, out[j], out[j - 1])) : (j -= 1) {
                const tmp = out[j];
                out[j] = out[j - 1];
                out[j - 1] = tmp;
            }
        }
    }
}
