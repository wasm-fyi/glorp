const std = @import("std");
const sdf = @import("sdf.zig");
const octree = @import("octree.zig");
const transvoxel = @import("transvoxel.zig");

// 32 MiB Memory64 workspace reset on every benchmark() call
var workspace: [32 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeF64(v: f64, scale: f64) i64 {
    return @intFromFloat(@round(v * scale));
}

fn runTerrainScene(
    fba: *std.heap.FixedBufferAllocator,
    kind: sdf.FieldKind,
    focus: sdf.Vec3,
    hasher: *std.hash.XxHash64,
) !void {
    const alloc = fba.allocator();
    const origin = sdf.Vec3{ .x = -2.0, .y = -2.0, .z = -2.0 };
    var tree = try octree.VoxelOctree.build(alloc, kind, origin, 4.0, 3, focus);
    const stats = try transvoxel.extractSeamlessLodMesh(alloc, kind, &tree, hasher);

    if (stats.regular_tris < 200 or stats.transition_tris == 0 or stats.seam_transitions_emitted == 0) {
        return error.InsufficientLodGeometry;
    }

    const q_area = quantizeF64(stats.total_area, 1e4);
    const q_vol = quantizeF64(stats.signed_volume, 1e4);
    hasher.update(std.mem.asBytes(&stats.leaf_chunks));
    hasher.update(std.mem.asBytes(&stats.regular_tris));
    hasher.update(std.mem.asBytes(&stats.transition_tris));
    hasher.update(std.mem.asBytes(&stats.unique_vertices));
    hasher.update(std.mem.asBytes(&stats.seam_transitions_emitted));
    hasher.update(std.mem.asBytes(&q_area));
    hasher.update(std.mem.asBytes(&q_vol));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&workspace);
    var hasher = std.hash.XxHash64.init(0x7EA9_5D0C_2026_0004);

    fba.reset();
    runTerrainScene(&fba, .alpine_overhang, .{ .x = 0.25, .y = 0.1, .z = -0.15 }, &hasher) catch return 0xDEAD_5001;

    fba.reset();
    runTerrainScene(&fba, .gyroid_cavern, .{ .x = -0.2, .y = 0.25, .z = 0.1 }, &hasher) catch return 0xDEAD_5002;

    return hasher.final();
}
