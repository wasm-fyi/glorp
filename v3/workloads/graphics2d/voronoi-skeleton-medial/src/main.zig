const std = @import("std");
const polygons = @import("polygons.zig");
const delaunay = @import("delaunay.zig");
const mat = @import("mat.zig");

var arena_storage: [2 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantize(val: f64) i64 {
    const clean = if (val == 0.0) 0.0 else val;
    return @intFromFloat(@round(clean * 1.0e6));
}

fn hashU32(hasher: *std.hash.XxHash64, v: u32) void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, v, .little);
    hasher.update(&buf);
}

fn hashI64(hasher: *std.hash.XxHash64, v: i64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(i64, &buf, v, .little);
    hasher.update(&buf);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_storage);
    const alloc = fba.allocator();

    const shapes = polygons.generateAllShapes(alloc) catch return 0;
    var hasher = std.hash.XxHash64.init(0x564f524f4e4f4933);

    for (shapes) |*shape| {
        const cdt = delaunay.Triangulation.buildCDT(alloc, shape) catch return 0;
        const axis = mat.MedialAxis.extractAndPrune(alloc, shape, &cdt) catch return 0;

        // Topological & geometric sanity checks
        if (axis.stats.raw_vertices == 0 or axis.stats.pruned_vertices == 0) return 0;
        if (axis.stats.components_before != axis.stats.components_after) return 0;
        if (axis.stats.total_skeleton_len <= 0.0) return 0;

        hashU32(&hasher, shape.name_id);
        hashU32(&hasher, axis.stats.raw_vertices);
        hashU32(&hasher, axis.stats.raw_arcs);
        hashU32(&hasher, axis.stats.pruned_vertices);
        hashU32(&hasher, axis.stats.pruned_arcs);
        hashU32(&hasher, axis.stats.components_before);
        hashU32(&hasher, axis.stats.components_after);
        hashI64(&hasher, quantize(axis.stats.total_skeleton_len));
        hashI64(&hasher, quantize(axis.stats.max_inscribed_radius));
        hashI64(&hasher, quantize(axis.stats.mean_inscribed_radius));

        for (axis.verts) |v| {
            if (!v.active) continue;
            hashI64(&hasher, quantize(v.pos.x));
            hashI64(&hasher, quantize(v.pos.y));
            hashI64(&hasher, quantize(v.radius));
            hashU32(&hasher, v.degree);
        }

        for (axis.arcs) |a| {
            if (!a.active) continue;
            hashU32(&hasher, a.u);
            hashU32(&hasher, a.v);
            hashI64(&hasher, quantize(a.arc_len));
            hashI64(&hasher, quantize(a.lambda_val));
            hashI64(&hasher, quantize(a.object_angle));
        }
    }

    return hasher.final();
}

test "CDT + MAT extraction and spike pruning invariants" {
    var fba = std.heap.FixedBufferAllocator.init(&arena_storage);
    const alloc = fba.allocator();

    const shapes = try polygons.generateAllShapes(alloc);
    try std.testing.expectEqual(@as(usize, 5), shapes.len);

    for (shapes) |*shape| {
        const cdt = try delaunay.Triangulation.buildCDT(alloc, shape);
        const axis = try mat.MedialAxis.extractAndPrune(alloc, shape, &cdt);
        try std.testing.expect(axis.stats.raw_vertices > 50);
        try std.testing.expect(axis.stats.pruned_vertices > 10);
        try std.testing.expect(axis.stats.pruned_vertices < axis.stats.raw_vertices);
        try std.testing.expectEqual(axis.stats.components_before, axis.stats.components_after);
        try std.testing.expectEqual(@as(u32, 1), axis.stats.components_after);
        std.debug.print(
            "shape={d}: verts={d}->{d}, arcs={d}->{d}, comps={d}->{d}, len={d:.2}, r_max={d:.2}, r_mean={d:.2}\n",
            .{
                shape.name_id,
                axis.stats.raw_vertices,
                axis.stats.pruned_vertices,
                axis.stats.raw_arcs,
                axis.stats.pruned_arcs,
                axis.stats.components_before,
                axis.stats.components_after,
                axis.stats.total_skeleton_len,
                axis.stats.max_inscribed_radius,
                axis.stats.mean_inscribed_radius,
            },
        );
    }

    const h1 = benchmark();
    const h2 = benchmark();
    try std.testing.expect(h1 != 0);
    try std.testing.expectEqual(h1, h2);
}
