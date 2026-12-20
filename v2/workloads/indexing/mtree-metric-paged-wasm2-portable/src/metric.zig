const std = @import("std");

pub const DIM: usize = 16;
pub const Vec4f = @Vector(4, f32);
pub const PointVec = [DIM]f32;

pub var g_dist_evals: u64 = 0;
pub var g_triangle_pruned: u64 = 0;

pub inline fn resetMetrics() void {
    g_dist_evals = 0;
    g_triangle_pruned = 0;
}

/// SIMD128 L2 metric distance over 16D f32 vectors (counts true metric evaluations).
pub inline fn metricDist(a: *const PointVec, b: *const PointVec) f32 {
    g_dist_evals += 1;
    var acc = Vec4f{ 0.0, 0.0, 0.0, 0.0 };
    comptime var k: usize = 0;
    inline while (k < DIM) : (k += 4) {
        const va: Vec4f = a[k..][0..4].*;
        const vb: Vec4f = b[k..][0..4].*;
        const d = va - vb;
        acc += d * d;
    }
    const sum_sq = @reduce(.Add, acc);
    return @sqrt(sum_sq);
}

/// Pure distance computation (for ground-truth verification without mutating pruning stats).
pub inline fn rawDist(a: *const PointVec, b: *const PointVec) f32 {
    var acc = Vec4f{ 0.0, 0.0, 0.0, 0.0 };
    comptime var k: usize = 0;
    inline while (k < DIM) : (k += 4) {
        const va: Vec4f = a[k..][0..4].*;
        const vb: Vec4f = b[k..][0..4].*;
        const d = va - vb;
        acc += d * d;
    }
    const sum_sq = @reduce(.Add, acc);
    return @sqrt(sum_sq);
}

pub const Dataset = struct {
    points: []PointVec,
    queries: []PointVec,
};

fn nextSplitMix(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn nextUnitSigned(state: *u64) f32 {
    var acc: i32 = 0;
    for (0..4) |_| {
        const r = nextSplitMix(state);
        acc += @as(i32, @intCast(r & 0xFFFF)) - 32768;
    }
    return @as(f32, @floatFromInt(acc)) * (1.0 / 65536.0);
}

pub fn generateDataset(alloc: std.mem.Allocator, n_pts: usize, n_queries: usize, seed: u64) !Dataset {
    var rng = seed;
    const num_clusters = 16;
    var centers: [num_clusters]PointVec = undefined;
    for (0..num_clusters) |c| {
        for (0..DIM) |d| {
            centers[c][d] = nextUnitSigned(&rng) * 6.0;
        }
    }

    const pts = try alloc.alloc(PointVec, n_pts);
    for (0..n_pts) |i| {
        const c = i % num_clusters;
        for (0..DIM) |d| {
            pts[i][d] = centers[c][d] + nextUnitSigned(&rng) * 0.9;
        }
    }

    const queries = try alloc.alloc(PointVec, n_queries);
    for (0..n_queries) |q| {
        const c = (q * 5 + 3) % num_clusters;
        for (0..DIM) |d| {
            queries[q][d] = centers[c][d] + nextUnitSigned(&rng) * 1.1;
        }
    }

    return .{ .points = pts, .queries = queries };
}
