const std = @import("std");

pub const Vec2 = struct {
    x: f64,
    y: f64,

    pub inline fn init(x: f64, y: f64) Vec2 {
        return .{ .x = x, .y = y };
    }

    pub inline fn add(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }

    pub inline fn sub(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }

    pub inline fn scale(a: Vec2, s: f64) Vec2 {
        return .{ .x = a.x * s, .y = a.y * s };
    }

    pub inline fn dot(a: Vec2, b: Vec2) f64 {
        return a.x * b.x + a.y * b.y;
    }

    pub inline fn cross(a: Vec2, b: Vec2) f64 {
        return a.x * b.y - a.y * b.x;
    }

    pub inline fn lenSq(a: Vec2) f64 {
        return a.x * a.x + a.y * a.y;
    }

    pub inline fn len(a: Vec2) f64 {
        return @sqrt(a.x * a.x + a.y * a.y);
    }

    pub inline fn perpLeft(a: Vec2) Vec2 {
        return .{ .x = -a.y, .y = a.x };
    }

    pub inline fn perpRight(a: Vec2) Vec2 {
        return .{ .x = a.y, .y = -a.x };
    }

    pub fn normalize(a: Vec2) ?Vec2 {
        const l = a.len();
        if (l <= 1e-12) return null;
        const inv = 1.0 / l;
        return .{ .x = a.x * inv, .y = a.y * inv };
    }
};

/// Intersect ray (p1 + t * d1) with ray (p2 + u * d2).
/// Returns intersection point if lines are not parallel.
pub fn intersectLines(p1: Vec2, d1: Vec2, p2: Vec2, d2: Vec2) ?Vec2 {
    const denom = d1.cross(d2);
    if (@abs(denom) <= 1e-10) return null;
    const diff = p2.sub(p1);
    const t = diff.cross(d2) / denom;
    return p1.add(d1.scale(t));
}

/// Append intermediate circular arc points around `center` with radius `r`
/// sweeping from unit vector `n0` to `n1` in direction `ccw`.
/// Does not emit `n0` or `n1` endpoints themselves (caller emits endpoints).
pub fn appendArcInterior(
    alloc: std.mem.Allocator,
    out: *std.ArrayListUnmanaged(Vec2),
    center: Vec2,
    r: f64,
    n0: Vec2,
    n1: Vec2,
    ccw: bool,
    tol: f64,
) !void {
    const a0 = std.math.atan2(n0.y, n0.x);
    const a1 = std.math.atan2(n1.y, n1.x);

    var sweep: f64 = a1 - a0;
    if (ccw) {
        while (sweep < 0.0) sweep += 2.0 * std.math.pi;
        while (sweep >= 2.0 * std.math.pi) sweep -= 2.0 * std.math.pi;
    } else {
        while (sweep > 0.0) sweep -= 2.0 * std.math.pi;
        while (sweep <= -2.0 * std.math.pi) sweep += 2.0 * std.math.pi;
    }

    const abs_sweep = @abs(sweep);
    if (abs_sweep < 1e-5 or r <= 1e-9) return;

    const clamped_tol = @max(1e-4, @min(tol, r * 0.5));
    const cos_step = 1.0 - clamped_tol / r;
    const max_step = 2.0 * std.math.acos(std.math.clamp(cos_step, -0.9999, 0.9999));
    const step_limit = @max(0.05, @min(max_step, std.math.pi / 4.0));
    const n_steps_f = @ceil(abs_sweep / step_limit);
    const n_steps: usize = @max(@as(usize, 1), @as(usize, @intFromFloat(n_steps_f)));

    if (n_steps <= 1) return;

    const da = sweep / @as(f64, @floatFromInt(n_steps));
    for (1..n_steps) |i| {
        const ang = a0 + da * @as(f64, @floatFromInt(i));
        try out.append(alloc, .{
            .x = center.x + r * @cos(ang),
            .y = center.y + r * @sin(ang),
        });
    }
}

/// Signed polygon area via shoelace formula (positive for CCW).
pub fn signedArea(pts: []const Vec2) f64 {
    if (pts.len < 3) return 0.0;
    var sum: f64 = 0.0;
    var prev = pts[pts.len - 1];
    for (pts) |cur| {
        sum += prev.x * cur.y - cur.x * prev.y;
        prev = cur;
    }
    return 0.5 * sum;
}

/// Total polyline length.
pub fn polylineLength(pts: []const Vec2, closed: bool) f64 {
    if (pts.len < 2) return 0.0;
    var total: f64 = 0.0;
    for (1..pts.len) |i| {
        total += pts[i].sub(pts[i - 1]).len();
    }
    if (closed) {
        total += pts[0].sub(pts[pts.len - 1]).len();
    }
    return total;
}
