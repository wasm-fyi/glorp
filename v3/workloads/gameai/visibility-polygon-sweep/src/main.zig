const std = @import("std");
const scene = @import("scene.zig");
const sweep = @import("sweep.zig");

pub extern "vis_mem" fn vis_mem_reset() void;
pub extern "vis_mem" fn vis_mem_upload_poly(src_ptr: [*]const scene.Vec2, num_verts: u64) void;
pub extern "vis_mem" fn vis_mem_compute_metrics(num_verts: u64, out_perim_ptr: *f64) f64;

var g_arena_buf: [2 * 1024 * 1024]u8 align(32) = undefined;

inline fn quantizeF64(v: f64, scale: f64) i64 {
    if (!std.math.isFinite(v)) return 0;
    const clamped = std.math.clamp(v * scale, -1_000_000_000_000.0, 1_000_000_000_000.0);
    return @intFromFloat(@round(clamped));
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    vis_mem_reset();

    var hasher = std.crypto.hash.Blake3.init(.{});

    for (0..6) |scene_id| {
        const sc = scene.buildScene(alloc, scene_id) catch return 0;
        const poly = sweep.buildVisibilityPolygon(alloc, sc) catch return 0;

        vis_mem_upload_poly(poly.ptr, @intCast(poly.len));
        var perim: f64 = 0.0;
        const area_x2 = vis_mem_compute_metrics(@intCast(poly.len), &perim);

        var words: [6]u64 = .{
            @intCast(scene_id),
            @intCast(sc.segments.len),
            @intCast(poly.len),
            @bitCast(quantizeF64(@abs(area_x2) * 0.5, 1000.0)),
            @bitCast(quantizeF64(perim, 1000.0)),
            @bitCast(quantizeF64(if (poly.len > 0) poly[0].x + poly[poly.len / 2].y else 0.0, 1000.0)),
        };
        hasher.update(std.mem.sliceAsBytes(&words));
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
