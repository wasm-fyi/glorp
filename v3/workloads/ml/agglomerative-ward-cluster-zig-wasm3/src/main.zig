const std = @import("std");
const ward = @import("ward.zig");
const Fnv1a_64 = std.hash.Fnv1a_64;

var heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn uniformF64(state: *u64) f64 {
    const bits = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(bits)) * (1.0 / @as(f64, @floatFromInt(@as(u64, 1) << 53)));
}

fn normalF64(state: *u64) f64 {
    const u1_raw = uniformF64(state);
    const uni1 = if (u1_raw < 1e-12) 1e-12 else u1_raw;
    const uni2 = uniformF64(state);
    const r = @sqrt(-2.0 * @log(uni1));
    return r * @cos(2.0 * std.math.pi * uni2);
}

fn hashU64(h: *Fnv1a_64, v: u64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    h.update(&buf);
}

fn hashF64(h: *Fnv1a_64, v: f64) void {
    hashU64(h, @bitCast(v));
}

fn verifyGoldenWard(alloc: std.mem.Allocator) bool {
    // 4 points in 2D forming two tight pairs: (0,0), (0,1) and (10,0), (10,1)
    const pts = [_]f64{
        0.0, 0.0,
        0.0, 1.0,
        10.0, 0.0,
        10.0, 1.0,
    };
    const linkage = ward.runWardClustering(alloc, &pts, 4, 2) catch return false;
    if (linkage.len != 3) return false;
    // First two merges have Ward SSE delta = 0.5 * 1^2 = 0.5; final merge = (2*2/4)*10^2 = 100.0
    if (@abs(linkage[0].ward_sse_delta - 0.5) > 1e-9) return false;
    if (@abs(linkage[1].ward_sse_delta - 0.5) > 1e-9) return false;
    if (@abs(linkage[2].ward_sse_delta - 100.0) > 1e-9) return false;
    return true;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    if (!verifyGoldenWard(alloc)) return 0xDEAD0001;

    const n: usize = 160;
    const dim: usize = 8;
    const k_clusters: usize = 6;

    const points = alloc.alloc(f64, n * dim) catch return 0xDEAD0002;
    var rng: u64 = 0x5741_5244_2026_0003;

    // 6 distinct cluster centers in R^8
    for (0..n) |i| {
        const cls = i % k_clusters;
        for (0..dim) |d| {
            const center: f64 = if (d == cls) 4.5 else if (d == (cls + 1) % dim) -3.0 else 0.4 * @as(f64, @floatFromInt(cls));
            const spread: f64 = 0.45 + 0.1 * @as(f64, @floatFromInt(d % 3));
            points[i * dim + d] = center + spread * normalF64(&rng);
        }
    }

    const linkage = ward.runWardClustering(alloc, points, n, dim) catch return 0xDEAD0003;

    // Check Ward SSE conservation: sum of all merge deltas == total dataset SSE
    var sum_deltas: f64 = 0.0;
    for (linkage) |step| {
        sum_deltas += step.ward_sse_delta;
    }
    const total_sse = ward.totalDatasetSSE(points, n, dim, alloc) catch return 0xDEAD0004;
    if (@abs(sum_deltas - total_sse) > 1e-6 * total_sse) return 0xDEAD0005;

    const cut = ward.cutDendrogram(alloc, points, linkage, n, dim, k_clusters) catch return 0xDEAD0006;

    // Cut at K clusters should capture most variance (within_sse << total_sse)
    if (!(cut.within_sse < total_sse * 0.35)) return 0xDEAD0007;

    var hasher = Fnv1a_64.init();
    hashF64(&hasher, total_sse);
    hashF64(&hasher, cut.within_sse);
    for (linkage) |s| {
        hashU64(&hasher, s.left);
        hashU64(&hasher, s.right);
        hashU64(&hasher, s.merged_size);
        hashF64(&hasher, s.ward_sse_delta);
    }
    for (cut.labels) |lbl| {
        hashU64(&hasher, lbl);
    }
    return hasher.final();
}
