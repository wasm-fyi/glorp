const std = @import("std");

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,

    pub inline fn zero() Vec3 {
        return .{ .x = 0.0, .y = 0.0, .z = 0.0 };
    }

    pub inline fn init(x: f64, y: f64, z: f64) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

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

    pub inline fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }

    pub inline fn normSq(a: Vec3) f64 {
        return a.x * a.x + a.y * a.y + a.z * a.z;
    }

    pub inline fn norm(a: Vec3) f64 {
        return @sqrt(a.normSq());
    }

    pub inline fn normalized(a: Vec3) Vec3 {
        const n = a.norm();
        if (n > 1.0e-15) return a.scale(1.0 / n);
        return .{ .x = 0.0, .y = 1.0, .z = 0.0 };
    }

    pub inline fn min(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = @min(a.x, b.x),
            .y = @min(a.y, b.y),
            .z = @min(a.z, b.z),
        };
    }

    pub inline fn max(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = @max(a.x, b.x),
            .y = @max(a.y, b.y),
            .z = @max(a.z, b.z),
        };
    }
};

pub const Aabb = struct {
    min: Vec3,
    max: Vec3,

    pub fn empty() Aabb {
        return .{
            .min = Vec3.init(1.0e30, 1.0e30, 1.0e30),
            .max = Vec3.init(-1.0e30, -1.0e30, -1.0e30),
        };
    }

    pub inline fn expandPoint(self: *Aabb, p: Vec3) void {
        self.min = Vec3.min(self.min, p);
        self.max = Vec3.max(self.max, p);
    }

    pub inline fn merge(a: Aabb, b: Aabb) Aabb {
        return .{
            .min = Vec3.min(a.min, b.min),
            .max = Vec3.max(a.max, b.max),
        };
    }

    pub inline fn pad(self: Aabb, eps: f64) Aabb {
        const v = Vec3.init(eps, eps, eps);
        return .{
            .min = self.min.sub(v),
            .max = self.max.add(v),
        };
    }

    pub inline fn centroid(self: Aabb) Vec3 {
        return self.min.add(self.max).scale(0.5);
    }

    pub inline fn overlaps(a: Aabb, b: Aabb) bool {
        return a.min.x <= b.max.x and a.max.x >= b.min.x and
            a.min.y <= b.max.y and a.max.y >= b.min.y and
            a.min.z <= b.max.z and a.max.z >= b.min.z;
    }
};

pub const PointTriResult = struct {
    dist_sq: f64,
    w0: f64,
    w1: f64,
    w2: f64,
    closest: Vec3,
    normal: Vec3,
};

/// Exact Voronoi-region closest point from point `p` to triangle `(a, b, c)`.
/// Returns barycentric weights (w0, w1, w2) summing to 1 and outward normal from triangle to `p`.
pub fn pointTriangleClosest(p: Vec3, a: Vec3, b: Vec3, c: Vec3) PointTriResult {
    const ab = b.sub(a);
    const ac = c.sub(a);
    const ap = p.sub(a);

    const d1 = ab.dot(ap);
    const d2 = ac.dot(ap);
    var w0: f64 = 0.0;
    var w1: f64 = 0.0;
    var w2: f64 = 0.0;

    if (d1 <= 0.0 and d2 <= 0.0) {
        w0 = 1.0;
    } else {
        const bp = p.sub(b);
        const d3 = ab.dot(bp);
        const d4 = ac.dot(bp);
        if (d3 >= 0.0 and d4 <= d3) {
            w1 = 1.0;
        } else {
            const vc = d1 * d4 - d3 * d2;
            if (vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0) {
                const v = d1 / (d1 - d3);
                w0 = 1.0 - v;
                w1 = v;
            } else {
                const cp = p.sub(c);
                const d5 = ab.dot(cp);
                const d6 = ac.dot(cp);
                if (d6 >= 0.0 and d5 <= d6) {
                    w2 = 1.0;
                } else {
                    const vb = d5 * d2 - d1 * d6;
                    if (vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0) {
                        const w = d2 / (d2 - d6);
                        w0 = 1.0 - w;
                        w2 = w;
                    } else {
                        const va = d3 * d6 - d5 * d4;
                        if (va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0) {
                            const w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
                            w1 = 1.0 - w;
                            w2 = w;
                        } else {
                            const denom = 1.0 / (va + vb + vc);
                            w1 = vb * denom;
                            w2 = vc * denom;
                            w0 = 1.0 - w1 - w2;
                        }
                    }
                }
            }
        }
    }

    const closest = a.scale(w0).add(b.scale(w1)).add(c.scale(w2));
    const diff = p.sub(closest);
    const dist_sq = diff.normSq();
    const normal = if (dist_sq > 1.0e-24)
        diff.scale(1.0 / @sqrt(dist_sq))
    else
        ab.cross(ac).normalized();

    return .{
        .dist_sq = dist_sq,
        .w0 = w0,
        .w1 = w1,
        .w2 = w2,
        .closest = closest,
        .normal = normal,
    };
}

pub const SegSegResult = struct {
    dist_sq: f64,
    s: f64,
    t: f64,
    c0: Vec3,
    c1: Vec3,
    normal: Vec3,
};

/// Robust clamped closest points between line segments (p0, p1) and (q0, q1) (Ericson, RTCD).
pub fn segmentSegmentClosest(p0: Vec3, p1: Vec3, q0: Vec3, q1: Vec3) SegSegResult {
    const d1 = p1.sub(p0);
    const d2 = q1.sub(q0);
    const r = p0.sub(q0);
    const a = d1.dot(d1);
    const e = d2.dot(d2);
    const f = d2.dot(r);

    var s: f64 = 0.0;
    var t: f64 = 0.0;

    if (a <= 1.0e-18 and e <= 1.0e-18) {
        s = 0.0;
        t = 0.0;
    } else if (a <= 1.0e-18) {
        s = 0.0;
        t = std.math.clamp(f / e, 0.0, 1.0);
    } else {
        const c = d1.dot(r);
        if (e <= 1.0e-18) {
            t = 0.0;
            s = std.math.clamp(-c / a, 0.0, 1.0);
        } else {
            const b = d1.dot(d2);
            const denom = a * e - b * b;
            if (denom > 1.0e-18) {
                s = std.math.clamp((b * f - c * e) / denom, 0.0, 1.0);
            } else {
                s = 0.0;
            }
            t = (b * s + f) / e;
            if (t < 0.0) {
                t = 0.0;
                s = std.math.clamp(-c / a, 0.0, 1.0);
            } else if (t > 1.0) {
                t = 1.0;
                s = std.math.clamp((b - c) / a, 0.0, 1.0);
            }
        }
    }

    const c0 = p0.add(d1.scale(s));
    const c1 = q0.add(d2.scale(t));
    const diff = c0.sub(c1);
    const dist_sq = diff.normSq();
    const normal = if (dist_sq > 1.0e-24)
        diff.scale(1.0 / @sqrt(dist_sq))
    else
        d1.cross(d2).normalized();

    return .{
        .dist_sq = dist_sq,
        .s = s,
        .t = t,
        .c0 = c0,
        .c1 = c1,
        .normal = normal,
    };
}
