const std = @import("std");
const m = @import("math3d.zig");
const sc = @import("scene.zig");
const cache_mod = @import("surfel_cache.zig");
const gi = @import("gi_integrator.zig");

const ARENA_BYTES: usize = 16 * 1024 * 1024;
var arena_mem: [ARENA_BYTES]u8 align(32) = undefined;

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    const width: u32 = 64;
    const height: u32 = 48;
    const frames: u32 = 4;

    var cache = try cache_mod.SurfelCache.init(alloc);
    const rgba_out = try alloc.alloc(u8, width * height * 4);
    var rng = m.Pcg32.init(0x53555246454C4749, 0x0000000000001337);

    var stats = cache_mod.CacheStats{
        .surfels_spawned = 0,
        .surfels_reused = 0,
        .hash_probes = 0,
        .gi_rays_traced = 0,
        .gather_hits = 0,
    };

    var blake3 = std.crypto.hash.Blake3.init(.{});

    for (0..frames) |f_u| {
        const f: u32 = @intCast(f_u);
        const scene = sc.Scene.forFrame(f);
        const cam = gi.Camera.forFrame(f, width, height);
        gi.renderSurfelGiFrame(&scene, &cam, &cache, f, &rng, rgba_out, &stats);
        blake3.update(rgba_out);
    }

    blake3.update(std.mem.asBytes(&stats));
    blake3.update(std.mem.asBytes(&cache.count));

    var digest: [32]u8 = undefined;
    blake3.final(&digest);
    return std.hash.Wyhash.hash(0x53555246454C3634, &digest);
}

export fn benchmark() u64 {
    return runPipeline() catch 0;
}
