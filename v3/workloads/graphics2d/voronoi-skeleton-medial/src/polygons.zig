const std = @import("std");
const math = std.math;
const Allocator = std.mem.Allocator;
const Vec2 = @import("geom.zig").Vec2;
const geom = @import("geom.zig");

pub const ContourRange = struct {
    start: usize,
    len: usize,
    is_hole: bool,
    perimeter: f64,
};

pub const Segment = struct {
    a: usize,
    b: usize,
    contour_id: u32,
};

pub const PolygonShape = struct {
    name_id: u32,
    vertices: []Vec2,
    contours: []ContourRange,
    cum_perimeter: []f64,
    contour_of_vertex: []u32,
    segments: []Segment,
    min_bound: Vec2,
    max_bound: Vec2,
    min_angle_rad: f64,
    min_lambda: f64,
    max_chord_geodesic_ratio: f64,

    pub fn containsPoint(self: *const PolygonShape, p: Vec2) bool {
        var inside = false;
        for (self.contours) |c| {
            const pts = self.vertices[c.start .. c.start + c.len];
            if (geom.pointInContour(p, pts)) {
                inside = !inside;
            }
        }
        return inside;
    }

    /// Shortest boundary geodesic distance between two vertices if on the same contour,
    /// otherwise returns +inf (opposite contours / hole-to-outer).
    pub fn boundaryGeodesic(self: *const PolygonShape, u: usize, v: usize) f64 {
        const cu = self.contour_of_vertex[u];
        const cv = self.contour_of_vertex[v];
        if (cu != cv) return math.inf(f64);
        const perim = self.contours[cu].perimeter;
        const d = @abs(self.cum_perimeter[u] - self.cum_perimeter[v]);
        return @min(d, perim - d);
    }
};

const ContourSpec = struct {
    pts: []const Vec2,
    is_hole: bool,
};

fn buildPolygonShape(
    alloc: Allocator,
    name_id: u32,
    specs: []const ContourSpec,
    min_angle_rad: f64,
    min_lambda: f64,
    max_chord_geodesic_ratio: f64,
) !PolygonShape {
    var total_verts: usize = 0;
    for (specs) |s| total_verts += s.pts.len;

    const vertices = try alloc.alloc(Vec2, total_verts);
    const contours = try alloc.alloc(ContourRange, specs.len);
    const cum_perimeter = try alloc.alloc(f64, total_verts);
    const contour_of_vertex = try alloc.alloc(u32, total_verts);
    const segments = try alloc.alloc(Segment, total_verts);

    var min_b = Vec2{ .x = math.inf(f64), .y = math.inf(f64) };
    var max_b = Vec2{ .x = -math.inf(f64), .y = -math.inf(f64) };

    var offset: usize = 0;
    for (specs, 0..) |s, cid| {
        const n = s.pts.len;
        var acc_len: f64 = 0.0;
        for (0..n) |i| {
            const idx = offset + i;
            const p = s.pts[i];
            vertices[idx] = p;
            contour_of_vertex[idx] = @intCast(cid);
            cum_perimeter[idx] = acc_len;
            const next_p = s.pts[(i + 1) % n];
            acc_len += p.dist(next_p);

            segments[idx] = .{
                .a = idx,
                .b = offset + ((i + 1) % n),
                .contour_id = @intCast(cid),
            };

            if (p.x < min_b.x) min_b.x = p.x;
            if (p.y < min_b.y) min_b.y = p.y;
            if (p.x > max_b.x) max_b.x = p.x;
            if (p.y > max_b.y) max_b.y = p.y;
        }
        contours[cid] = .{
            .start = offset,
            .len = n,
            .is_hole = s.is_hole,
            .perimeter = acc_len,
        };
        offset += n;
    }

    return .{
        .name_id = name_id,
        .vertices = vertices,
        .contours = contours,
        .cum_perimeter = cum_perimeter,
        .contour_of_vertex = contour_of_vertex,
        .segments = segments,
        .min_bound = min_b,
        .max_bound = max_b,
        .min_angle_rad = min_angle_rad,
        .min_lambda = min_lambda,
        .max_chord_geodesic_ratio = max_chord_geodesic_ratio,
    };
}

fn subdividePolyline(alloc: Allocator, corners: []const Vec2, max_step: f64) ![]Vec2 {
    var list = std.ArrayList(Vec2).empty;
    const n = corners.len;
    for (0..n) |i| {
        const a = corners[i];
        const b = corners[(i + 1) % n];
        const d = a.dist(b);
        const steps: usize = @max(@as(usize, 1), @as(usize, @intFromFloat(@ceil(d / max_step))));
        for (0..steps) |k| {
            const t = @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(steps));
            try list.append(alloc, .{
                .x = a.x + (b.x - a.x) * t,
                .y = a.y + (b.y - a.y) * t,
            });
        }
    }
    return list.toOwnedSlice(alloc);
}

pub fn generateAllShapes(alloc: Allocator) ![]PolygonShape {
    const shapes = try alloc.alloc(PolygonShape, 5);

    // 1. Non-convex 8-pointed Star with subtle boundary harmonics (induces spurious spikes)
    {
        const n: usize = 160;
        const pts = try alloc.alloc(Vec2, n);
        for (0..n) |i| {
            const theta = (2.0 * math.pi * @as(f64, @floatFromInt(i))) / @as(f64, @floatFromInt(n));
            const r = 50.0 + 23.0 * @cos(8.0 * theta) + 1.4 * @sin(24.0 * theta);
            pts[i] = .{ .x = r * @cos(theta), .y = r * @sin(theta) };
        }
        shapes[0] = try buildPolygonShape(
            alloc,
            0,
            &.{.{ .pts = pts, .is_hole = false }},
            0.95, // min object angle (rad, ~54 deg)
            4.2, // min lambda
            0.68, // max chord/geodesic ratio
        );
    }

    // 2. 10-Tooth Precision Gear with Circular Bore Hole
    {
        const n_outer: usize = 220;
        const outer = try alloc.alloc(Vec2, n_outer);
        for (0..n_outer) |i| {
            const theta = (2.0 * math.pi * @as(f64, @floatFromInt(i))) / @as(f64, @floatFromInt(n_outer));
            const tooth_wave = @max(-1.0, @min(1.0, 1.85 * @cos(10.0 * theta)));
            const r = 50.0 + 8.5 * tooth_wave + 0.45 * @sin(30.0 * theta);
            outer[i] = .{ .x = r * @cos(theta), .y = r * @sin(theta) };
        }

        const n_hole: usize = 64;
        const hole = try alloc.alloc(Vec2, n_hole);
        for (0..n_hole) |i| {
            // Clockwise winding for hole
            const theta = -(2.0 * math.pi * @as(f64, @floatFromInt(i))) / @as(f64, @floatFromInt(n_hole));
            const r = 18.0 + 0.35 * @cos(8.0 * theta);
            hole[i] = .{ .x = r * @cos(theta), .y = r * @sin(theta) };
        }

        shapes[1] = try buildPolygonShape(
            alloc,
            1,
            &.{
                .{ .pts = outer, .is_hole = false },
                .{ .pts = hole, .is_hole = true },
            },
            0.90,
            3.8,
            0.70,
        );
    }

    // 3. Chamfered L-Shape Bracket with Rectangular Cutout Hole
    {
        const outer_corners = [_]Vec2{
            .{ .x = 4.0, .y = 0.0 },
            .{ .x = 96.0, .y = 0.0 },
            .{ .x = 100.0, .y = 4.0 },
            .{ .x = 100.0, .y = 30.0 },
            .{ .x = 96.0, .y = 34.0 },
            .{ .x = 42.0, .y = 34.0 },
            .{ .x = 38.0, .y = 38.0 },
            .{ .x = 38.0, .y = 96.0 },
            .{ .x = 34.0, .y = 100.0 },
            .{ .x = 4.0, .y = 100.0 },
            .{ .x = 0.0, .y = 96.0 },
            .{ .x = 0.0, .y = 4.0 },
        };
        const hole_corners = [_]Vec2{
            .{ .x = 12.0, .y = 10.0 },
            .{ .x = 10.0, .y = 12.0 },
            .{ .x = 10.0, .y = 24.0 },
            .{ .x = 12.0, .y = 26.0 },
            .{ .x = 24.0, .y = 26.0 },
            .{ .x = 26.0, .y = 24.0 },
            .{ .x = 26.0, .y = 12.0 },
            .{ .x = 24.0, .y = 10.0 },
        };
        const outer = try subdividePolyline(alloc, &outer_corners, 2.8);
        const hole = try subdividePolyline(alloc, &hole_corners, 2.5);
        shapes[2] = try buildPolygonShape(
            alloc,
            2,
            &.{
                .{ .pts = outer, .is_hole = false },
                .{ .pts = hole, .is_hole = true },
            },
            0.85,
            3.5,
            0.72,
        );
    }

    // 4. Eccentric Lobed Ring with Offset Perturbed Hole
    {
        const n_outer: usize = 144;
        const outer = try alloc.alloc(Vec2, n_outer);
        for (0..n_outer) |i| {
            const theta = (2.0 * math.pi * @as(f64, @floatFromInt(i))) / @as(f64, @floatFromInt(n_outer));
            const r = 60.0 + 3.5 * @cos(3.0 * theta) + 0.9 * @sin(15.0 * theta);
            outer[i] = .{ .x = r * @cos(theta), .y = r * @sin(theta) };
        }

        const n_hole: usize = 96;
        const hole = try alloc.alloc(Vec2, n_hole);
        for (0..n_hole) |i| {
            const theta = -(2.0 * math.pi * @as(f64, @floatFromInt(i))) / @as(f64, @floatFromInt(n_hole));
            const r = 21.0 + 1.4 * @sin(4.0 * theta);
            hole[i] = .{ .x = 13.0 + r * @cos(theta), .y = 5.0 + r * @sin(theta) };
        }

        shapes[3] = try buildPolygonShape(
            alloc,
            3,
            &.{
                .{ .pts = outer, .is_hole = false },
                .{ .pts = hole, .is_hole = true },
            },
            0.92,
            3.6,
            0.70,
        );
    }

    // 5. Sinuous S-Curve Ribbon Polygon with Rounded Endcaps
    {
        const rail_steps: usize = 80;
        const cap_steps: usize = 12;
        var list = std.ArrayList(Vec2).empty;

        const spine = struct {
            fn eval(s: f64) struct { p: Vec2, n: Vec2, w: f64 } {
                const k = math.pi / 60.0;
                const y = 20.0 * @sin(s * k);
                const dydx = 20.0 * k * @cos(s * k);
                const inv_len = 1.0 / @sqrt(1.0 + dydx * dydx);
                const n = Vec2{ .x = -dydx * inv_len, .y = inv_len };
                const w = 10.5 + 2.2 * @cos(s * (math.pi / 30.0)) + 0.45 * @sin(s * (math.pi / 5.0));
                return .{ .p = .{ .x = s, .y = y }, .n = n, .w = w };
            }
        }.eval;

        // Top rail: s from -60 to +60
        for (0..rail_steps) |i| {
            const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(rail_steps));
            const s = -60.0 + 120.0 * t;
            const st = spine(s);
            try list.append(alloc, st.p.add(st.n.scale(st.w)));
        }

        // Right endcap around s = +60
        {
            const st = spine(60.0);
            const base_ang = math.atan2(st.n.y, st.n.x);
            for (0..cap_steps) |i| {
                const frac = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(cap_steps));
                const ang = base_ang - frac * math.pi;
                try list.append(alloc, .{
                    .x = st.p.x + st.w * @cos(ang),
                    .y = st.p.y + st.w * @sin(ang),
                });
            }
        }

        // Bottom rail: s from +60 to -60
        for (0..rail_steps) |i| {
            const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(rail_steps));
            const s = 60.0 - 120.0 * t;
            const st = spine(s);
            try list.append(alloc, st.p.sub(st.n.scale(st.w)));
        }

        // Left endcap around s = -60
        {
            const st = spine(-60.0);
            const base_ang = math.atan2(-st.n.y, -st.n.x);
            for (0..cap_steps) |i| {
                const frac = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(cap_steps));
                const ang = base_ang - frac * math.pi;
                try list.append(alloc, .{
                    .x = st.p.x + st.w * @cos(ang),
                    .y = st.p.y + st.w * @sin(ang),
                });
            }
        }

        const pts = try list.toOwnedSlice(alloc);
        shapes[4] = try buildPolygonShape(
            alloc,
            4,
            &.{.{ .pts = pts, .is_hole = false }},
            0.90,
            3.5,
            0.70,
        );
    }

    return shapes;
}
