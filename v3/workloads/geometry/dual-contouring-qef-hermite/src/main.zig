const std = @import("std");
const sdf = @import("sdf.zig");
const oct = @import("octree.zig");
const contour = @import("contour.zig");

var g_arena_buf: [12 * 1024 * 1024]u8 align(16) = undefined;

fn quantizeF32(v: f32) i32 {
    if (!std.math.isFinite(v)) return 0;
    const s = std.math.clamp(v * 100000.0, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(s));
}

pub export fn benchmark() u64 {
    comptime {
        if (@bitSizeOf(usize) != 64) {
            @compileError("dual-contouring-qef-hermite requires wasm64 (memory64)");
        }
    }

    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var hasher = std.hash.XxHash64.init(0xD0A1_C047_0E00_0001);

    // 1. Build depth-5 (32^3) Memory64 Hermite Octree over [-2.4, 2.4]^3
    var builder = oct.OctreeBuilder.init(alloc);
    const root = (builder.build(.{ .x = -2.4, .y = -2.4, .z = -2.4 }, 4.8, 5) catch return 0xDEAD0001) orelse return 0xDEAD0002;
    if (builder.leaf_count < 800 or builder.hermite_cursor < 2000) return 0xDEAD0003;

    var hdr: [3]u64 = .{ builder.leaf_count, builder.internal_count, builder.hermite_cursor };
    hasher.update(std.mem.sliceAsBytes(&hdr));

    // 2. Contour full-resolution Hermite octree (before simplification)
    const fine_mesh = contour.contourOctree(root, alloc) catch return 0xDEAD0004;
    if (fine_mesh.verts.items.len < 500 or fine_mesh.tris.items.len < 1000) return 0xDEAD0005;

    // Verify surface accuracy: evaluate |SDF(v)| on contoured QEF vertices
    var max_abs_sdf: f32 = 0.0;
    var sum_abs_sdf: f32 = 0.0;
    const sdf_vals = alloc.alloc(f32, fine_mesh.verts.items.len) catch return 0xDEAD0006;
    for (fine_mesh.verts.items, 0..) |v, i| {
        const av = @abs(sdf.evalSdf(v));
        sdf_vals[i] = av;
        sum_abs_sdf += av;
        if (av > max_abs_sdf) max_abs_sdf = av;
    }
    std.sort.pdq(f32, sdf_vals, {}, std.sort.asc(f32));
    const median_sdf = sdf_vals[sdf_vals.len / 2];
    if (median_sdf > 0.08) return 0xDEAD0007;

    // Compute fine mesh area and triangle normal stats
    var fine_area: f32 = 0.0;
    for (fine_mesh.tris.items) |t| {
        const p0 = fine_mesh.verts.items[t.v0];
        const p1 = fine_mesh.verts.items[t.v1];
        const p2 = fine_mesh.verts.items[t.v2];
        fine_area += 0.5 * p1.sub(p0).cross(p2.sub(p0)).norm();
    }

    var fine_stats: [6]u32 = .{
        @intCast(fine_mesh.verts.items.len),
        @intCast(fine_mesh.tris.items.len),
        fine_mesh.quad_count,
        @bitCast(quantizeF32(fine_area)),
        @bitCast(quantizeF32(median_sdf)),
        @bitCast(quantizeF32(max_abs_sdf)),
    };
    hasher.update(std.mem.sliceAsBytes(&fine_stats));

    // 3. Apply Ju-Losasso bottom-up QEF octree simplification (threshold = 0.008) & re-contour
    const simp_root = builder.simplify(root, 0.008) orelse return 0xDEAD0008;
    const coarse_mesh = contour.contourOctree(simp_root, alloc) catch return 0xDEAD0009;
    if (coarse_mesh.tris.items.len == 0 or coarse_mesh.tris.items.len >= fine_mesh.tris.items.len) {
        return 0xDEAD000A;
    }

    var coarse_area: f32 = 0.0;
    for (coarse_mesh.tris.items) |t| {
        const p0 = coarse_mesh.verts.items[t.v0];
        const p1 = coarse_mesh.verts.items[t.v1];
        const p2 = coarse_mesh.verts.items[t.v2];
        coarse_area += 0.5 * p1.sub(p0).cross(p2.sub(p0)).norm();
    }

    var coarse_stats: [5]u32 = .{
        builder.collapsed_count,
        @intCast(coarse_mesh.verts.items.len),
        @intCast(coarse_mesh.tris.items.len),
        coarse_mesh.quad_count,
        @bitCast(quantizeF32(coarse_area)),
    };
    hasher.update(std.mem.sliceAsBytes(&coarse_stats));

    // Hash sampled contoured vertex coordinates
    const step = @max(coarse_mesh.verts.items.len / 64, 1);
    var vi: usize = 0;
    while (vi < coarse_mesh.verts.items.len) : (vi += step) {
        const p = coarse_mesh.verts.items[vi];
        var coords: [3]i32 = .{ quantizeF32(p.x), quantizeF32(p.y), quantizeF32(p.z) };
        hasher.update(std.mem.sliceAsBytes(&coords));
    }

    return hasher.final();
}
