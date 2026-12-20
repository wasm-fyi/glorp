const std = @import("std");
const vp = @import("vptree.zig");

var g_arena_buf: [4 * 1024 * 1024]u8 = undefined;

fn splitmix64(x_in: u64) u64 {
    var z = x_in +% 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn randUnitFloat(rng: *u64) f32 {
    rng.* = splitmix64(rng.*);
    const mant: u32 = @intCast((rng.* >> 40) & 0xFFFFFF);
    return (@as(f32, @floatFromInt(mant)) / 16777216.0) * 2.0 - 1.0;
}

fn bruteForceKnn(
    allocator: std.mem.Allocator,
    points: []const vp.Point,
    query: *const vp.Point,
    metric: vp.Metric,
    k: usize,
    out: []vp.Neighbor,
) !void {
    const all = try allocator.alloc(vp.Neighbor, points.len);
    for (points, 0..) |*pt, idx| {
        all[idx] = .{
            .dist = vp.metricDistance(query, pt, metric),
            .id = @intCast(idx),
        };
    }
    std.sort.pdq(vp.Neighbor, all, {}, vp.ascNeighborLess);
    @memcpy(out[0..k], all[0..k]);
}

fn verifyKAT(allocator: std.mem.Allocator) !bool {
    var pts = try allocator.alloc(vp.Point, 32);
    for (0..32) |i| {
        @memset(&pts[i].coords, 0.0);
        pts[i].coords[0] = @floatFromInt(i);
        pts[i].coords[1] = @floatFromInt((i * 3) % 7);
    }
    var tree = try vp.VPTree.build(allocator, pts, .l2_euclidean);
    var q: vp.Point = undefined;
    @memset(&q.coords, 0.0);
    q.coords[0] = 10.2;
    q.coords[1] = 2.0;

    var got: [4]vp.Neighbor = undefined;
    var ref: [4]vp.Neighbor = undefined;
    const cnt = try tree.knnSearch(allocator, &q, 4, &got);
    if (cnt != 4) return false;
    try bruteForceKnn(allocator, pts, &q, .l2_euclidean, 4, &ref);
    for (0..4) |i| {
        if (@abs(got[i].dist - ref[i].dist) > 1e-5) return false;
    }
    return true;
}

fn generateClusteredPoints(
    allocator: std.mem.Allocator,
    n: usize,
    seed: u64,
) ![]vp.Point {
    const num_clusters = 16;
    var centroids: [num_clusters]vp.Point = undefined;
    var rng = seed;
    for (0..num_clusters) |c| {
        for (0..vp.DIM) |d| {
            centroids[c].coords[d] = randUnitFloat(&rng) * 3.0;
        }
    }

    const pts = try allocator.alloc(vp.Point, n);
    for (0..n) |i| {
        const cid = i % num_clusters;
        for (0..vp.DIM) |d| {
            // Tight cluster spread (~0.25) so metric hyperspheres prune aggressively
            pts[i].coords[d] = centroids[cid].coords[d] + randUnitFloat(&rng) * 0.25;
        }
    }
    return pts;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    if (!(try verifyKAT(allocator))) return error.KatFailed;

    var hasher = std.hash.Fnv1a_64.init();
    const n: usize = 768;
    const num_queries: usize = 24;
    const k: usize = 8;

    const metrics = [_]vp.Metric{ .l2_euclidean, .cosine_chord, .l1_manhattan };

    for (metrics, 0..) |metric, m_idx| {
        const pts = try generateClusteredPoints(allocator, n, 0xCAFEBABE0001 +% @as(u64, m_idx) * 17);
        var tree = try vp.VPTree.build(allocator, pts, metric);

        var rng: u64 = 0x13579BDF2468ACE0 +% @as(u64, m_idx) * 999;
        var got: [k]vp.Neighbor = undefined;
        var ref: [k]vp.Neighbor = undefined;

        for (0..num_queries) |q_idx| {
            var q: vp.Point = undefined;
            const anchor = (q_idx * 31) % n;
            for (0..vp.DIM) |d| {
                q.coords[d] = pts[anchor].coords[d] + randUnitFloat(&rng) * 0.15;
            }
            const cnt = try tree.knnSearch(allocator, &q, k, &got);
            if (cnt != k) return error.BadKnnCount;

            try bruteForceKnn(allocator, pts, &q, metric, k, &ref);
            for (0..k) |j| {
                if (@abs(got[j].dist - ref[j].dist) > 1e-4) {
                    return error.KnnRecallMismatch;
                }
                const qdist: u32 = @intFromFloat(@round(@min(got[j].dist, 1000.0) * 1024.0));
                var buf: [8]u8 = undefined;
                std.mem.writeInt(u32, buf[0..4], got[j].id, .little);
                std.mem.writeInt(u32, buf[4..8], qdist, .little);
                hasher.update(&buf);
            }
        }

        // Verify VP-Tree actually pruned distance computations vs brute-force (n * num_queries)
        if (tree.dist_evals >= n * num_queries) {
            return error.NoPruningOccurred;
        }
        var ebuf: [8]u8 = undefined;
        std.mem.writeInt(u64, &ebuf, tree.dist_evals, .little);
        hasher.update(&ebuf);
    }

    return hasher.final();
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch |err| {
        return 0xDEAD0000 | @as(u64, @intFromError(err));
    };
}
