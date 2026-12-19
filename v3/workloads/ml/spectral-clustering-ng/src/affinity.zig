const std = @import("std");

pub extern "spec_mem" fn spec_mem_reset(n: u64) void;
pub extern "spec_mem" fn spec_mem_store_row(row_idx: u64, n: u64, src_ptr: u64) void;
pub extern "spec_mem" fn spec_mem_normalize_sym(n: u64, inv_d_ptr: u64) void;
pub extern "spec_mem" fn spec_mem_matvec(n: u64, v_ptr: u64, y_ptr: u64) void;
pub extern "spec_mem" fn spec_mem_load_row(row_idx: u64, n: u64, dst_ptr: u64) void;

pub const Rng = struct {
    state: u64,

    pub fn init(seed: u64) Rng {
        return .{ .state = seed };
    }

    pub fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9E37_79B9_7F4A_7C15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xBF58_476D_1CE4_E5B9;
        z = (z ^ (z >> 27)) *% 0x94D0_49BB_1331_11EB;
        return z ^ (z >> 31);
    }

    pub fn nextUnit(self: *Rng) f32 {
        return @as(f32, @floatFromInt(self.nextU64() >> 40)) * (1.0 / 16_777_216.0);
    }

    pub fn nextGaussian(self: *Rng, sigma: f32) f32 {
        const u_1 = @max(self.nextUnit(), 1.0e-7);
        const u_2 = self.nextUnit();
        return sigma * @sqrt(-2.0 * @log(u_1)) * @cos(2.0 * std.math.pi * u_2);
    }
};

pub const ManifoldDataset = struct {
    n: usize,
    d: usize,
    k: usize,
    points: []f32, // [n * d]
    true_labels: []u8,
};

/// Synthesizes 3 concentric rings in 2D embedded in 4D with small orthogonal noise.
pub fn buildConcentricRings(alloc: std.mem.Allocator, n: usize, seed: u64) !ManifoldDataset {
    const d: usize = 4;
    const k: usize = 3;
    const points = try alloc.alloc(f32, n * d);
    const labels = try alloc.alloc(u8, n);
    var rng = Rng.init(seed);

    const radii = [_]f32{ 1.0, 2.6, 4.4 };
    const per_cluster = n / k;

    for (0..n) |i| {
        const c = @min(i / per_cluster, k - 1);
        labels[i] = @intCast(c);
        const idx_in_c = i - c * per_cluster;
        const frac = @as(f32, @floatFromInt(idx_in_c)) / @as(f32, @floatFromInt(per_cluster));
        const theta = 2.0 * std.math.pi * frac + rng.nextGaussian(0.05);
        const r = radii[c] + rng.nextGaussian(0.08);
        points[i * d + 0] = r * @cos(theta);
        points[i * d + 1] = r * @sin(theta);
        points[i * d + 2] = rng.nextGaussian(0.06);
        points[i * d + 3] = rng.nextGaussian(0.06);
    }

    return .{ .n = n, .d = d, .k = k, .points = points, .true_labels = labels };
}

/// Synthesizes two interlocking moons + a separated Gaussian blob (3 clusters in 4D).
pub fn buildTwoMoonsPlusBlob(alloc: std.mem.Allocator, n: usize, seed: u64) !ManifoldDataset {
    const d: usize = 4;
    const k: usize = 3;
    const points = try alloc.alloc(f32, n * d);
    const labels = try alloc.alloc(u8, n);
    var rng = Rng.init(seed);

    const per_cluster = n / k;
    for (0..n) |i| {
        const c = @min(i / per_cluster, k - 1);
        labels[i] = @intCast(c);
        const idx_in_c = i - c * per_cluster;
        const frac = @as(f32, @floatFromInt(idx_in_c)) / @as(f32, @floatFromInt(per_cluster));
        const angle = std.math.pi * frac;

        if (c == 0) {
            points[i * d + 0] = 2.0 * @cos(angle) + rng.nextGaussian(0.07);
            points[i * d + 1] = 2.0 * @sin(angle) + rng.nextGaussian(0.07);
        } else if (c == 1) {
            points[i * d + 0] = 2.0 * (1.0 - @cos(angle)) + rng.nextGaussian(0.07);
            points[i * d + 1] = 2.0 * (0.25 - @sin(angle)) + rng.nextGaussian(0.07);
        } else {
            points[i * d + 0] = 5.4 + rng.nextGaussian(0.32);
            points[i * d + 1] = 0.5 + rng.nextGaussian(0.32);
        }
        points[i * d + 2] = rng.nextGaussian(0.05);
        points[i * d + 3] = rng.nextGaussian(0.05);
    }

    return .{ .n = n, .d = d, .k = k, .points = points, .true_labels = labels };
}

/// Builds the RBF affinity matrix W in secondary memory `$spec_mem` and applies
/// Ng-Jordan-Weiss symmetric degree normalization A = D^{-1/2} W D^{-1/2}.
/// Returns the degree vector `degrees` (length `n`) for Normalized Cut evaluation.
pub fn buildNormalizedAffinity(
    alloc: std.mem.Allocator,
    ds: ManifoldDataset,
    sigma: f32,
) ![]f32 {
    const n = ds.n;
    const d = ds.d;
    const inv_two_sigma2 = 1.0 / (2.0 * sigma * sigma);

    const row_buf = try alloc.alloc(f32, n);
    const degrees = try alloc.alloc(f32, n);
    const inv_sqrt_d = try alloc.alloc(f32, n);

    spec_mem_reset(@intCast(n));

    for (0..n) |i| {
        const pi = ds.points[i * d ..][0..d];
        var deg: f32 = 0.0;
        for (0..n) |j| {
            if (i == j) {
                row_buf[j] = 0.0;
                continue;
            }
            const pj = ds.points[j * d ..][0..d];
            var dist2: f32 = 0.0;
            for (0..d) |dim| {
                const diff = pi[dim] - pj[dim];
                dist2 += diff * diff;
            }
            const w = @exp(-dist2 * inv_two_sigma2);
            row_buf[j] = w;
            deg += w;
        }
        degrees[i] = deg;
        inv_sqrt_d[i] = if (deg > 1.0e-12) 1.0 / @sqrt(deg) else 0.0;
        spec_mem_store_row(@intCast(i), @intCast(n), @intFromPtr(row_buf.ptr));
    }

    spec_mem_normalize_sym(@intCast(n), @intFromPtr(inv_sqrt_d.ptr));
    return degrees;
}
