const std = @import("std");
const flatten = @import("flatten.zig");
const tile_bin = @import("tile_bin.zig");
const fine = @import("fine_simd.zig");
const scene = @import("scene.zig");

// Static workspace + framebuffer (reset every benchmark() call for strict purity & idempotency)
var g_arena_buf: [2 * 1024 * 1024]u8 = undefined;
var g_fb: fine.Framebuffer = .{};
var g_rgba8: [tile_bin.WIDTH * tile_bin.HEIGHT * 4]u8 = undefined;

inline fn mix64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 0x100000001B3;
    x ^= x >> 33;
    return x;
}

/// Verify exact analytic coverage area conservation across tile boundaries and sub-pixel offsets!
fn verifyAnalyticInvariants(allocator: std.mem.Allocator, grid: *tile_bin.TileGrid) !void {
    var pb = flatten.PathBuilder.init(allocator);
    var segs: std.ArrayListUnmanaged(flatten.Segment) = .empty;

    // 1. Axis-aligned 100x100 square spanning 7x7 tiles: exact analytic coverage == 10000.0
    pb.clear();
    try pb.addRect(30.0, 40.0, 130.0, 140.0);
    try flatten.flattenPath(allocator, pb.cmds.items, .{}, 0.25, &segs);
    try grid.binSegments(segs.items);
    const area1 = fine.totalCoverageSum(grid, .non_zero);
    if (@abs(area1 - 10000.0) > 0.01) return error.AxisSquareAreaFailed;

    // 2. Sub-pixel shifted 100x100 square [30.35, 130.35] x [40.65, 140.65]: exact coverage == 10000.0
    pb.clear();
    try pb.addRect(30.35, 40.65, 130.35, 140.65);
    try flatten.flattenPath(allocator, pb.cmds.items, .{}, 0.25, &segs);
    try grid.binSegments(segs.items);
    const area2 = fine.totalCoverageSum(grid, .non_zero);
    if (@abs(area2 - 10000.0) > 0.05) return error.SubpixelSquareAreaFailed;

    // 3. Even-Odd nested concentric squares: 100x100 minus 50x50 == 7500.0
    pb.clear();
    try pb.addRect(20.0, 20.0, 120.0, 120.0);
    try pb.addRect(45.0, 45.0, 95.0, 95.0);
    try flatten.flattenPath(allocator, pb.cmds.items, .{}, 0.25, &segs);
    try grid.binSegments(segs.items);
    const area3 = fine.totalCoverageSum(grid, .even_odd);
    if (@abs(area3 - 7500.0) > 0.05) return error.EvenOddHoleAreaFailed;

    // 4. Rotated 80x80 square (area == 6400.0) crossing arbitrary diagonal tile boundaries!
    pb.clear();
    try pb.addRect(88.0, 88.0, 168.0, 168.0);
    const rot = flatten.Affine.rotationAround(128.0, 128.0, 0.57, 0.0, 0.0);
    try flatten.flattenPath(allocator, pb.cmds.items, rot, 0.25, &segs);
    try grid.binSegments(segs.items);
    const area4 = fine.totalCoverageSum(grid, .non_zero);
    if (@abs(area4 - 6400.0) > 0.05) return error.RotatedSquareAreaFailed;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    var grid = tile_bin.TileGrid.init(allocator);
    try verifyAnalyticInvariants(allocator, &grid);

    var acc: u64 = 14695981039346656037;

    // Render 4 animated frames of the 7-layer vector scene (28 full tile-bin + SIMD fine raster passes!)
    var frame: u32 = 0;
    while (frame < 4) : (frame += 1) {
        const st = try scene.renderSceneFrame(allocator, &g_fb, &grid, frame);
        g_fb.packRgba8(&g_rgba8);

        const frame_hash = std.hash.Wyhash.hash(@as(u64, 0x56454C4C4F5F3136) +% frame, &g_rgba8);
        acc = mix64(acc, frame_hash);
        acc = mix64(acc, (@as(u64, st.active_tiles) << 32) | st.solid_tiles);
        acc = mix64(acc, st.segments_evaluated);
    }

    return acc;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch |err| switch (err) {
        error.AxisSquareAreaFailed => 0xDEAD_0001,
        error.SubpixelSquareAreaFailed => 0xDEAD_0002,
        error.EvenOddHoleAreaFailed => 0xDEAD_0003,
        error.RotatedSquareAreaFailed => 0xDEAD_0004,
        error.OutOfMemory => 0xDEAD_0005,
    };
}
