const std = @import("std");
const flatten = @import("flatten.zig");
const tile_bin = @import("tile_bin.zig");
const fine = @import("fine_simd.zig");

fn renderPathLayer(
    allocator: std.mem.Allocator,
    pb: *flatten.PathBuilder,
    segs: *std.ArrayListUnmanaged(flatten.Segment),
    grid: *tile_bin.TileGrid,
    fb: *fine.Framebuffer,
    xform: flatten.Affine,
    fill_rule: flatten.FillRule,
    brush: fine.Brush,
    total_stats: *fine.RenderStats,
) !void {
    try flatten.flattenPath(allocator, pb.cmds.items, xform, 0.22, segs);
    try grid.binSegments(segs.items);
    const st = fine.rasterizeGridSimd(grid, fill_rule, brush, fb);
    total_stats.active_tiles += st.active_tiles;
    total_stats.solid_tiles += st.solid_tiles;
    total_stats.segments_evaluated += st.segments_evaluated;
}

/// Render a rich 7-layer vector graphics scene (cubic Béziers, quadratic waves, Even-Odd compound emblem,
/// translucent ribbons, radial & linear gradients, and stroked geometric star) into the 256x256 tiled framebuffer.
pub fn renderSceneFrame(
    allocator: std.mem.Allocator,
    fb: *fine.Framebuffer,
    grid: *tile_bin.TileGrid,
    frame_idx: u32,
) !fine.RenderStats {
    var pb = flatten.PathBuilder.init(allocator);
    var segs: std.ArrayListUnmanaged(flatten.Segment) = .empty;
    var stats = fine.RenderStats{};

    const phase: f32 = @as(f32, @floatFromInt(frame_idx)) * 0.28;
    const xform = flatten.Affine.rotationAround(128.0, 128.0, phase * 0.35, @sin(phase) * 5.0, @cos(phase) * 4.0);

    // Clear with deep midnight navy
    fb.clear(.{ .r = 0.05, .g = 0.08, .b = 0.16, .a = 1.0 });

    // Layer 1: Radial gradient twilight orb & backdrop disk
    pb.clear();
    try pb.addCircle(128.0, 128.0, 118.0);
    try renderPathLayer(allocator, &pb, &segs, grid, fb, .{}, .non_zero, .{
        .radial = .{
            .cx = 128.0 + @cos(phase) * 18.0,
            .cy = 104.0 + @sin(phase) * 12.0,
            .inv_r = 1.0 / 128.0,
            .c0 = .{ .r = 0.98, .g = 0.68, .b = 0.28, .a = 0.95 },
            .c1 = .{ .r = 0.72, .g = 0.22, .b = 0.42, .a = 0.90 },
            .c2 = .{ .r = 0.10, .g = 0.12, .b = 0.28, .a = 0.95 },
        },
    }, &stats);

    // Layer 2: Layered cubic-Bézier mountain waves (linear gradient)
    pb.clear();
    try pb.moveTo(-10.0, 260.0);
    try pb.lineTo(-10.0, 158.0);
    try pb.cubicTo(42.0, 92.0, 88.0, 198.0, 134.0, 132.0);
    try pb.cubicTo(176.0, 74.0, 218.0, 168.0, 266.0, 144.0);
    try pb.lineTo(266.0, 260.0);
    try pb.close();
    try renderPathLayer(allocator, &pb, &segs, grid, fb, .{}, .non_zero, .{
        .linear = .{
            .x0 = 0.0,
            .y0 = 100.0,
            .dx = 0.0,
            .dy = 1.0 / 156.0,
            .c0 = .{ .r = 0.18, .g = 0.34, .b = 0.58, .a = 0.92 },
            .c1 = .{ .r = 0.09, .g = 0.18, .b = 0.35, .a = 0.96 },
            .c2 = .{ .r = 0.03, .g = 0.06, .b = 0.14, .a = 1.00 },
        },
    }, &stats);

    // Layer 3: Even-Odd compound starburst + concentric cutout rings (tests Even-Odd winding & backdrop prefix!)
    pb.clear();
    const star_pts: usize = 12;
    var i: usize = 0;
    while (i < star_pts * 2) : (i += 1) {
        const ang = @as(f32, @floatFromInt(i)) * (std.math.pi / @as(f32, @floatFromInt(star_pts)));
        const r: f32 = if ((i & 1) == 0) 96.0 else 44.0;
        const x = 128.0 + r * @cos(ang);
        const y = 128.0 + r * @sin(ang);
        if (i == 0) try pb.moveTo(x, y) else try pb.lineTo(x, y);
    }
    try pb.close();
    // Same-orientation inner rings -> carved out cleanly by Even-Odd fill rule!
    try pb.addCircle(128.0, 128.0, 62.0);
    try pb.addCircle(128.0, 128.0, 34.0);
    try renderPathLayer(allocator, &pb, &segs, grid, fb, xform, .even_odd, .{
        .linear = .{
            .x0 = 32.0,
            .y0 = 32.0,
            .dx = 192.0 / (192.0 * 192.0 + 192.0 * 192.0),
            .dy = 192.0 / (192.0 * 192.0 + 192.0 * 192.0),
            .c0 = .{ .r = 0.14, .g = 0.88, .b = 0.78, .a = 0.82 },
            .c1 = .{ .r = 0.25, .g = 0.56, .b = 0.96, .a = 0.85 },
            .c2 = .{ .r = 0.68, .g = 0.24, .b = 0.92, .a = 0.82 },
        },
    }, &stats);

    // Layer 4: 8-petal cubic Bézier botanical rosette (high per-tile curve density)
    pb.clear();
    var p: usize = 0;
    while (p < 8) : (p += 1) {
        const a0 = @as(f32, @floatFromInt(p)) * (std.math.pi * 0.25);
        const a_mid = a0 + 0.18;
        const a1 = a0 + 0.36;
        const tip_x = 128.0 + 82.0 * @cos(a_mid);
        const tip_y = 128.0 + 82.0 * @sin(a_mid);
        try pb.moveTo(128.0, 128.0);
        try pb.cubicTo(
            128.0 + 38.0 * @cos(a0 - 0.14),
            128.0 + 38.0 * @sin(a0 - 0.14),
            128.0 + 68.0 * @cos(a0 + 0.04),
            128.0 + 68.0 * @sin(a0 + 0.04),
            tip_x,
            tip_y,
        );
        try pb.cubicTo(
            128.0 + 68.0 * @cos(a1 - 0.04),
            128.0 + 68.0 * @sin(a1 - 0.04),
            128.0 + 38.0 * @cos(a1 + 0.14),
            128.0 + 38.0 * @sin(a1 + 0.14),
            128.0,
            128.0,
        );
        try pb.close();
    }
    try renderPathLayer(allocator, &pb, &segs, grid, fb, xform, .non_zero, .{
        .radial = .{
            .cx = 128.0,
            .cy = 128.0,
            .inv_r = 1.0 / 88.0,
            .c0 = .{ .r = 1.00, .g = 0.95, .b = 0.45, .a = 0.72 },
            .c1 = .{ .r = 0.96, .g = 0.44, .b = 0.28, .a = 0.68 },
            .c2 = .{ .r = 0.85, .g = 0.14, .b = 0.46, .a = 0.62 },
        },
    }, &stats);

    // Layer 5: Swooshing calligraphic S-ribbon (quadratic + cubic compound path)
    pb.clear();
    try pb.moveTo(22.0, 212.0);
    try pb.cubicTo(58.0, 94.0, 152.0, 186.0, 236.0, 44.0);
    try pb.quadTo(246.0, 56.0, 232.0, 74.0);
    try pb.cubicTo(156.0, 212.0, 72.0, 122.0, 34.0, 224.0);
    try pb.close();
    try renderPathLayer(allocator, &pb, &segs, grid, fb, .{}, .non_zero, .{
        .solid = .{ .r = 0.98, .g = 0.96, .b = 0.90, .a = 0.58 },
    }, &stats);

    // Layer 6: Stroked geometric hexagram frame expanded into filled stroke capsules
    var hex_pts: [12]flatten.Vec2 = undefined;
    for (0..12) |k| {
        const ang = @as(f32, @floatFromInt(k)) * (std.math.pi / 6.0) + 0.15;
        const r: f32 = if ((k & 1) == 0) 106.0 else 76.0;
        hex_pts[k] = .{ .x = 128.0 + r * @cos(ang), .y = 128.0 + r * @sin(ang) };
    }
    try flatten.expandStrokedPolyline(allocator, &hex_pts, 4.5, xform, &segs);
    try grid.binSegments(segs.items);
    const st_stroke = fine.rasterizeGridSimd(grid, .non_zero, .{
        .solid = .{ .r = 0.96, .g = 0.82, .b = 0.34, .a = 0.88 },
    }, fb);
    stats.active_tiles += st_stroke.active_tiles;
    stats.solid_tiles += st_stroke.solid_tiles;
    stats.segments_evaluated += st_stroke.segments_evaluated;

    // Layer 7: Fine sub-pixel vector glyphs/dots ring testing sub-pixel antialiasing accuracy
    pb.clear();
    for (0..16) |d| {
        const ang = @as(f32, @floatFromInt(d)) * (std.math.pi / 8.0) - phase * 0.5;
        const cx = 128.0 + 114.0 * @cos(ang);
        const cy = 128.0 + 114.0 * @sin(ang);
        try pb.addCircle(cx, cy, 4.25);
    }
    try renderPathLayer(allocator, &pb, &segs, grid, fb, .{}, .non_zero, .{
        .solid = .{ .r = 1.0, .g = 1.0, .b = 1.0, .a = 0.92 },
    }, &stats);

    return stats;
}
