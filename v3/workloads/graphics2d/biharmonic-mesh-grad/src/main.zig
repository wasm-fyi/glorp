const std = @import("std");
const mg = @import("mesh_gen.zig");
const fem = @import("fem_assembly.zig");
const pcg = @import("pcg_solver.zig");
const raster = @import("raster_eval.zig");

/// Deterministic 2 MiB arena in 64-bit linear memory, reset on every benchmark() call.
var g_arena_buf: [2 * 1024 * 1024]u8 align(32) = undefined;

inline fn quantizeF64(v: f64, scale: f64) i64 {
    if (!std.math.isFinite(v)) return 0;
    const s = std.math.clamp(v * scale, -2_000_000_000_000.0, 2_000_000_000_000.0);
    return @intFromFloat(@round(s));
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    pcg.grad_mem_reset();

    var hasher = std.crypto.hash.Blake3.init(.{});
    const pin_weight: f64 = 500.0;

    for (0..3) |d_id| {
        const dom = mg.buildDomain(alloc, @intCast(d_id)) catch return 0;
        const sys = fem.assembleBiLaplacianFem(alloc, dom, pin_weight) catch return 0;
        const res = pcg.solveBiharmonicGrad(alloc, dom, sys, pin_weight, 220) catch return 0;
        const rast = raster.rasterizeDomain(alloc, dom, res.rgba_f32) catch return 0;

        var words: [10]u64 = .{
            @intCast(dom.verts.len),
            @intCast(dom.tris.len),
            res.iterations,
            @bitCast(quantizeF64(res.residual_l2, 1_000_000.0)),
            @bitCast(quantizeF64(res.biharmonic_energy, 10_000.0)),
            @bitCast(@as(i64, res.slab_norm_q)),
            rast.covered_pixels,
            @bitCast(quantizeF64(rast.mean_luminance, 100_000.0)),
            @bitCast(quantizeF64(rast.smoothness_tv, 10_000.0)),
            rast.pixel_hash,
        };
        hasher.update(std.mem.sliceAsBytes(&words));
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
