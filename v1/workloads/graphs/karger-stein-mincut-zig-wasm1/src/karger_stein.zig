const std = @import("std");
const graph = @import("graph.zig");
const DenseGraph = graph.DenseGraph;
const MAX_N = graph.MAX_N;

pub const KargerSteinStats = struct {
    min_cut: u32,
    contractions: u64,
    leaf_evals: u64,
};

fn sampleWeightedEdge(g: *const DenseGraph, cur_n: usize, rng: *std.Random.SplitMix64) struct { u: usize, v: usize } {
    const twice_total: u64 = g.total_weight * 2;
    if (twice_total == 0) return .{ .u = 0, .v = 1 };

    var target: u64 = rng.next() % twice_total;
    var u: usize = 0;
    while (u < cur_n) : (u += 1) {
        const d: u64 = g.deg[u];
        if (target < d) break;
        target -= d;
    }
    if (u >= cur_n) u = cur_n - 1;

    const row = g.w[u * MAX_N ..];
    var v: usize = 0;
    while (v < cur_n) : (v += 1) {
        const w: u64 = row[v];
        if (target < w) break;
        target -= w;
    }
    if (v >= cur_n or v == u) {
        v = (u + 1) % cur_n;
    }
    return .{ .u = u, .v = v };
}

fn contractUntil(g: *DenseGraph, cur_n_in: usize, target_n: usize, rng: *std.Random.SplitMix64, contractions: *u64) usize {
    var cur_n = cur_n_in;
    while (cur_n > target_n) {
        if (g.total_weight == 0) {
            // Disconnected graph already has a 0-cut
            cur_n = g.contractAndSwapLast(0, cur_n - 1, cur_n);
            contractions.* += 1;
            continue;
        }
        const e = sampleWeightedEdge(g, cur_n, rng);
        cur_n = g.contractAndSwapLast(e.u, e.v, cur_n);
        contractions.* += 1;
    }
    return cur_n;
}

/// Exact exhaustive min-cut on the small contracted core (cur_n <= 6).
fn smallExactCut(g: *const DenseGraph, cur_n: usize) u32 {
    if (cur_n <= 1) return std.math.maxInt(u32);
    if (cur_n == 2) return g.w[0 * MAX_N + 1];

    var best: u32 = std.math.maxInt(u32);
    // Fix vertex 0 on side A; iterate non-empty masks over [1..cur_n) excluding all-ones
    const limit: u32 = (@as(u32, 1) << @intCast(cur_n - 1)) - 1;
    var mask: u32 = 0;
    while (mask < limit) : (mask += 1) {
        // Side A = {0} union {i+1 : bit i is 1}
        const full_mask: u32 = 1 | (mask << 1);
        var cut: u32 = 0;
        for (0..cur_n) |u| {
            if (((full_mask >> @intCast(u)) & 1) == 0) continue;
            for (0..cur_n) |v| {
                if (((full_mask >> @intCast(v)) & 1) == 0) {
                    cut += g.w[u * MAX_N + v];
                }
            }
        }
        if (cut < best) best = cut;
    }
    return best;
}

fn fastMinCutRec(
    g: *const DenseGraph,
    cur_n: usize,
    allocator: std.mem.Allocator,
    rng: *std.Random.SplitMix64,
    contractions: *u64,
    leaf_evals: *u64,
) u32 {
    if (cur_n <= 6) {
        leaf_evals.* += 1;
        return smallExactCut(g, cur_n);
    }

    // t = ceil(1 + n / sqrt(2))
    const nf: f64 = @floatFromInt(cur_n);
    const tf: f64 = @ceil(1.0 + nf / @sqrt(2.0));
    const t: usize = @min(cur_n - 1, @max(@as(usize, 2), @as(usize, @intFromFloat(tf))));

    const branch1 = allocator.create(DenseGraph) catch unreachable;
    branch1.* = g.*;
    const n1 = contractUntil(branch1, cur_n, t, rng, contractions);
    const c1 = fastMinCutRec(branch1, n1, allocator, rng, contractions, leaf_evals);
    allocator.destroy(branch1);

    const branch2 = allocator.create(DenseGraph) catch unreachable;
    branch2.* = g.*;
    const n2 = contractUntil(branch2, cur_n, t, rng, contractions);
    const c2 = fastMinCutRec(branch2, n2, allocator, rng, contractions, leaf_evals);
    allocator.destroy(branch2);

    return @min(c1, c2);
}

pub fn runKargerStein(
    g: *const DenseGraph,
    trials: usize,
    seed: u64,
    allocator: std.mem.Allocator,
) KargerSteinStats {
    var rng = std.Random.SplitMix64.init(seed);
    var stats = KargerSteinStats{
        .min_cut = std.math.maxInt(u32),
        .contractions = 0,
        .leaf_evals = 0,
    };

    for (0..trials) |_| {
        const c = fastMinCutRec(g, g.n, allocator, &rng, &stats.contractions, &stats.leaf_evals);
        if (c < stats.min_cut) {
            stats.min_cut = c;
        }
    }

    return stats;
}
