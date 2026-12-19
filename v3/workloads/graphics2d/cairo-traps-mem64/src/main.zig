const std = @import("std");
const scenes = @import("scenes.zig");
const bo = @import("bentley_ottmann.zig");

var g_arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantF64(v: f64, scale: f64) i64 {
    if (!std.math.isFinite(v)) return 0;
    const s = std.math.clamp(v * scale, -2_000_000_000_000.0, 2_000_000_000_000.0);
    return @intFromFloat(@round(s));
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    bo.trap_slab_reset();

    var hasher = std.crypto.hash.Blake3.init(.{});
    var slab_cursor: u64 = 0;

    for (0..4) |s| {
        const raw = scenes.buildSceneEdges(alloc, @intCast(s)) catch return 0;

        const r_nz = bo.tessellateScene(alloc, raw, slab_cursor, false) catch return 0;
        slab_cursor += r_nz.num_trapezoids;

        const r_eo = bo.tessellateScene(alloc, raw, slab_cursor, true) catch return 0;
        slab_cursor += r_eo.num_trapezoids;

        var words: [8]u64 = .{
            r_nz.num_input_edges,
            r_nz.num_intersections,
            r_nz.num_trapezoids,
            @bitCast(quantF64(r_nz.slab_area_nonzero, 100.0)),
            r_nz.trap_hash,
            r_eo.num_trapezoids,
            @bitCast(quantF64(r_eo.slab_area_evenodd, 100.0)),
            r_eo.trap_hash,
        };
        hasher.update(std.mem.sliceAsBytes(&words));
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
