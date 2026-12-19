const std = @import("std");

pub const MAX_VERTS: usize = 64;

pub const Vec2 = struct {
    x: f64,
    y: f64,

    pub inline fn add(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }

    pub inline fn sub(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }

    pub inline fn scale(a: Vec2, s: f64) Vec2 {
        return .{ .x = a.x * s, .y = a.y * s };
    }

    pub inline fn distSq(a: Vec2, b: Vec2) f64 {
        const dx = a.x - b.x;
        const dy = a.y - b.y;
        return dx * dx + dy * dy;
    }
};

pub const Polygon = struct {
    pts: [MAX_VERTS]Vec2 = undefined,
    len: usize = 0,

    pub fn area(self: *const Polygon) f64 {
        if (self.len < 3) return 0.0;
        var sum: f64 = 0.0;
        var i: usize = 0;
        while (i < self.len) : (i += 1) {
            const p0 = self.pts[i];
            const p1 = self.pts[(i + 1) % self.len];
            sum += p0.x * p1.y - p1.x * p0.y;
        }
        return 0.5 * @abs(sum);
    }

    pub fn maxRadiusSq(self: *const Polygon, center: Vec2) f64 {
        var r2: f64 = 0.0;
        var i: usize = 0;
        while (i < self.len) : (i += 1) {
            const d2 = self.pts[i].distSq(center);
            if (d2 > r2) r2 = d2;
        }
        return r2;
    }
};

/// Sutherland-Hodgman half-plane clipper keeping points satisfying:
///   nx * p.x + ny * p.y <= c
pub fn clipHalfPlane(poly: *const Polygon, nx: f64, ny: f64, c: f64) Polygon {
    var out: Polygon = .{};
    if (poly.len < 3) return out;

    var prev = poly.pts[poly.len - 1];
    var prev_val = nx * prev.x + ny * prev.y - c;
    var prev_in = prev_val <= 1e-11;

    var i: usize = 0;
    while (i < poly.len) : (i += 1) {
        const curr = poly.pts[i];
        const curr_val = nx * curr.x + ny * curr.y - c;
        const curr_in = curr_val <= 1e-11;

        if (curr_in != prev_in) {
            const denom = prev_val - curr_val;
            var t: f64 = 0.5;
            if (@abs(denom) > 1e-14) {
                t = std.math.clamp(prev_val / denom, 0.0, 1.0);
            }
            if (out.len < MAX_VERTS) {
                out.pts[out.len] = .{
                    .x = prev.x + t * (curr.x - prev.x),
                    .y = prev.y + t * (curr.y - prev.y),
                };
                out.len += 1;
            }
        }
        if (curr_in and out.len < MAX_VERTS) {
            out.pts[out.len] = curr;
            out.len += 1;
        }
        prev = curr;
        prev_val = curr_val;
        prev_in = curr_in;
    }
    return out;
}
