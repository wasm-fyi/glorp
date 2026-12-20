const std = @import("std");

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub inline fn scale(a: Vec3, s: f64) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub inline fn dot(a: Vec3, b: Vec3) f64 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub inline fn lenSq(a: Vec3) f64 {
        return dot(a, a);
    }

    pub inline fn len(a: Vec3) f64 {
        return std.math.sqrt(dot(a, a));
    }

    pub inline fn lerp(a: Vec3, b: Vec3, t: f64) Vec3 {
        return .{
            .x = a.x + (b.x - a.x) * t,
            .y = a.y + (b.y - a.y) * t,
            .z = a.z + (b.z - a.z) * t,
        };
    }
};

pub const Capsule = struct {
    p0: Vec3,
    p1: Vec3,
    v0: Vec3,
    v1: Vec3,
    radius: f64,

    pub inline fn atTime(self: Capsule, dt: f64) Capsule {
        return .{
            .p0 = self.p0.add(self.v0.scale(dt)),
            .p1 = self.p1.add(self.v1.scale(dt)),
            .v0 = self.v0,
            .v1 = self.v1,
            .radius = self.radius,
        };
    }
};

pub const CapsuleContact = struct {
    t1: f64,
    t2: f64,
    c1: Vec3,
    c2: Vec3,
    normal: Vec3,
    segment_dist: f64,
    signed_dist: f64,
    colliding: bool,
};

inline fn clamp01(v: f64) f64 {
    return std.math.clamp(v, 0.0, 1.0);
}

/// Exact analytical closest points between two 3D line segments (Ericson, Real-Time Collision Detection).
/// Handles degenerate point segments, parallel segments, and full endpoint clamping without iteration.
pub fn closestSegmentPoints(p1: Vec3, q1: Vec3, p2: Vec3, q2: Vec3) struct { t1: f64, t2: f64, c1: Vec3, c2: Vec3, dist_sq: f64 } {
    const eps: f64 = 1e-12;
    const d1 = q1.sub(p1);
    const d2 = q2.sub(p2);
    const r = p1.sub(p2);

    const a = d1.lenSq();
    const e = d2.lenSq();
    const f = d2.dot(r);

    var s: f64 = 0.0;
    var t: f64 = 0.0;

    if (a <= eps and e <= eps) {
        s = 0.0;
        t = 0.0;
    } else if (a <= eps) {
        s = 0.0;
        t = clamp01(f / e);
    } else {
        const c = d1.dot(r);
        if (e <= eps) {
            t = 0.0;
            s = clamp01(-c / a);
        } else {
            const b = d1.dot(d2);
            const denom = a * e - b * b;

            if (denom > eps * a * e) {
                s = clamp01((b * f - c * e) / denom);
            } else {
                // Parallel or nearly parallel segments: pick midpoint projection
                s = 0.5;
            }

            const tnom = b * s + f;
            if (tnom < 0.0) {
                t = 0.0;
                s = clamp01(-c / a);
            } else if (tnom > e) {
                t = 1.0;
                s = clamp01((b - c) / a);
            } else {
                t = tnom / e;
            }
        }
    }

    const c1 = p1.add(d1.scale(s));
    const c2 = p2.add(d2.scale(t));
    const diff = c1.sub(c2);
    return .{
        .t1 = s,
        .t2 = t,
        .c1 = c1,
        .c2 = c2,
        .dist_sq = diff.lenSq(),
    };
}

/// Evaluates exact shortest distance, contact normal (pointing from B toward A),
/// and penetration/separation for a pair of 3D capsules.
pub fn collideCapsules(a: Capsule, b: Capsule) CapsuleContact {
    const cp = closestSegmentPoints(a.p0, a.p1, b.p0, b.p1);
    const delta = cp.c1.sub(cp.c2);
    const dist = std.math.sqrt(cp.dist_sq);

    var normal: Vec3 = undefined;
    if (dist > 1e-11) {
        const inv = 1.0 / dist;
        normal = delta.scale(inv);
    } else {
        // Coincident segments: construct deterministic fallback normal orthogonal to segment A
        const axis = a.p1.sub(a.p0);
        var perp = Vec3{ .x = -axis.y, .y = axis.x, .z = 0.0 };
        if (perp.lenSq() < 1e-12) {
            perp = Vec3{ .x = 0.0, .y = -axis.z, .z = axis.y };
        }
        const plen = perp.len();
        normal = if (plen > 1e-12) perp.scale(1.0 / plen) else Vec3{ .x = 0.0, .y = 1.0, .z = 0.0 };
    }

    const sum_r = a.radius + b.radius;
    const signed_dist = dist - sum_r;
    return .{
        .t1 = cp.t1,
        .t2 = cp.t2,
        .c1 = cp.c1,
        .c2 = cp.c2,
        .normal = normal,
        .segment_dist = dist,
        .signed_dist = signed_dist,
        .colliding = signed_dist <= 0.0,
    };
}
