const std = @import("std");

/// Fixed-point 24.8 coordinate (1 unit = 256 subpixel units)
pub const FP_SHIFT = 8;
pub const FP_SCALE: f64 = 256.0;

pub const RawEdge = struct {
    p1x: i64,
    p1y: i64,
    p2x: i64,
    p2y: i64,
    dir: i32, // +1 downward, -1 upward (after normalizing p1.y <= p2.y)
};

fn addContourEdges(
    edges: []RawEdge,
    cursor: *usize,
    pts: []const [2]f64,
) void {
    const n = pts.len;
    for (0..n) |i| {
        const j = (i + 1) % n;
        const x1: i64 = @intFromFloat(@round(pts[i][0] * FP_SCALE));
        const y1: i64 = @intFromFloat(@round(pts[i][1] * FP_SCALE));
        const x2: i64 = @intFromFloat(@round(pts[j][0] * FP_SCALE));
        const y2: i64 = @intFromFloat(@round(pts[j][1] * FP_SCALE));
        if (y1 == y2) continue; // horizontal edges contribute zero vertical span to traps
        if (y1 < y2) {
            edges[cursor.*] = .{ .p1x = x1, .p1y = y1, .p2x = x2, .p2y = y2, .dir = 1 };
        } else {
            edges[cursor.*] = .{ .p1x = x2, .p1y = y2, .p2x = x1, .p2y = y1, .dir = -1 };
        }
        cursor.* += 1;
    }
}

/// Generates 4 self-intersecting / multi-contour CAD scenes for Bentley-Ottmann trapezoidation:
///   0: Interlocking twin star gears
///   1: Dense Lissajous figure-knot ribbon (self-intersecting)
///   2: Diagonal PCB trace hatch lattice (many crossings)
///   3: Concentric notched CAD rings with crossing spokes
pub fn buildSceneEdges(alloc: std.mem.Allocator, scene_id: u32) ![]RawEdge {
    if (scene_id == 0) {
        const n1: usize = 24;
        const n2: usize = 20;
        var pts1 = try alloc.alloc([2]f64, n1);
        var pts2 = try alloc.alloc([2]f64, n2);
        for (0..n1) |i| {
            const a = (@as(f64, @floatFromInt(i)) * 2.0 * std.math.pi) / @as(f64, @floatFromInt(n1));
            const r: f64 = if ((i & 1) == 0) 92.0 else 48.0;
            pts1[i] = .{ 120.0 + r * @cos(a), 120.0 + r * @sin(a) };
        }
        for (0..n2) |i| {
            const a = (@as(f64, @floatFromInt(i)) * 2.0 * std.math.pi) / @as(f64, @floatFromInt(n2)) + 0.17;
            const r: f64 = if ((i & 1) == 0) 84.0 else 36.0;
            pts2[i] = .{ 148.0 + r * @cos(a), 126.0 + r * @sin(a) };
        }
        const buf = try alloc.alloc(RawEdge, n1 + n2);
        var cur: usize = 0;
        addContourEdges(buf, &cur, pts1);
        addContourEdges(buf, &cur, pts2);
        return buf[0..cur];
    } else if (scene_id == 1) {
        const n: usize = 48;
        var pts = try alloc.alloc([2]f64, n);
        for (0..n) |i| {
            const t = (@as(f64, @floatFromInt(i)) * 2.0 * std.math.pi) / @as(f64, @floatFromInt(n));
            pts[i] = .{
                150.0 + 115.0 * @sin(3.0 * t + 0.2),
                150.0 + 105.0 * @sin(4.0 * t),
            };
        }
        const buf = try alloc.alloc(RawEdge, n);
        var cur: usize = 0;
        addContourEdges(buf, &cur, pts);
        return buf[0..cur];
    } else if (scene_id == 2) {
        // 6 overlapping rotated rectangles forming a hatched CAD trace grid
        const num_bars: usize = 6;
        const buf = try alloc.alloc(RawEdge, num_bars * 4);
        var cur: usize = 0;
        for (0..num_bars) |b| {
            const bf: f64 = @floatFromInt(b);
            const ang: f64 = if (b < 3) 0.55 else -0.68;
            const ca = @cos(ang);
            const sa = @sin(ang);
            const offset = ((bf - @as(f64, if (b < 3) 1.0 else 4.0)) * 34.0);
            const cx = 140.0 + offset * (-sa);
            const cy = 140.0 + offset * ca;
            const hw: f64 = 110.0;
            const hh: f64 = 11.0;
            const local = [4][2]f64{
                .{ -hw, -hh },
                .{ hw, -hh },
                .{ hw, hh },
                .{ -hw, hh },
            };
            var world: [4][2]f64 = undefined;
            for (0..4) |k| {
                world[k] = .{
                    cx + local[k][0] * ca - local[k][1] * sa,
                    cy + local[k][0] * sa + local[k][1] * ca,
                };
            }
            addContourEdges(buf, &cur, &world);
        }
        return buf[0..cur];
    } else {
        const n: usize = 36;
        var pts = try alloc.alloc([2]f64, n);
        for (0..n) |i| {
            const t = (@as(f64, @floatFromInt(i)) * 2.0 * std.math.pi) / @as(f64, @floatFromInt(n));
            const r = 70.0 + 38.0 * @cos(5.0 * t);
            pts[i] = .{ 140.0 + r * @cos(2.0 * t), 140.0 + r * @sin(2.0 * t) };
        }
        const buf = try alloc.alloc(RawEdge, n);
        var cur: usize = 0;
        addContourEdges(buf, &cur, pts);
        return buf[0..cur];
    }
}
