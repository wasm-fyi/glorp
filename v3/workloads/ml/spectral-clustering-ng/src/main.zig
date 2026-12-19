const std = @import("std");
const affinity = @import("affinity.zig");
const lanczos = @import("lanczos.zig");
const kmeans = @import("kmeans.zig");

/// 2 MiB primary memory64 arena, reset on every benchmark() call.
var g_arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeF32(v: f32, scale: f32) i32 {
    if (!std.math.isFinite(v)) return 0;
    const s = @as(f64, v) * @as(f64, scale);
    const clamped = std.math.clamp(s, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(clamped));
}

fn runSpectralPipeline(
    alloc: std.mem.Allocator,
    hasher: *std.crypto.hash.Blake3,
    ds: affinity.ManifoldDataset,
    sigma: f32,
    lanczos_steps: usize,
    seed: u64,
) !void {
    const degrees = try affinity.buildNormalizedAffinity(alloc, ds, sigma);
    const emb = try lanczos.computeSpectralEmbedding(alloc, ds.n, ds.k, lanczos_steps, seed ^ 0xA5A5_5A5A);
    const res = try kmeans.runKMeansPlusPlus(
        alloc,
        emb.rows,
        ds.n,
        ds.k,
        ds.true_labels,
        degrees,
        seed ^ 0x1357_2468,
    );

    var metrics = [_]i32{
        @intCast(ds.n),
        @intCast(ds.k),
        quantizeF32(res.purity, 10_000.0),
        quantizeF32(res.inertia, 10_000.0),
        quantizeF32(res.ncut, 10_000.0),
    };
    hasher.update(std.mem.sliceAsBytes(&metrics));

    for (emb.top_eigenvalues) |ev| {
        const q = [_]i32{quantizeF32(ev, 100_000.0)};
        hasher.update(std.mem.sliceAsBytes(&q));
    }
    hasher.update(res.assignments);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();
    var hasher = std.crypto.hash.Blake3.init(.{});

    // Scenario 1: Three Concentric Rings (N=192, K=3, sigma=0.35)
    const ds_rings = affinity.buildConcentricRings(alloc, 192, 0x5350_4543_0001) catch return 0;
    runSpectralPipeline(alloc, &hasher, ds_rings, 0.35, 28, 0x5350_4543_1001) catch return 0;

    // Scenario 2: Two Interlocking Moons + Gaussian Blob (N=192, K=3, sigma=0.32)
    const ds_moons = affinity.buildTwoMoonsPlusBlob(alloc, 192, 0x5350_4543_0002) catch return 0;
    runSpectralPipeline(alloc, &hasher, ds_moons, 0.32, 28, 0x5350_4543_2002) catch return 0;

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
