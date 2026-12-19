const std = @import("std");

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn init(x: f32, y: f32, z: f32) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub inline fn scale(a: Vec3, s: f32) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub inline fn dot(a: Vec3, b: Vec3) f32 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub inline fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }

    pub inline fn lenSq(a: Vec3) f32 {
        return dot(a, a);
    }

    pub inline fn len(a: Vec3) f32 {
        return @sqrt(lenSq(a));
    }

    pub fn normalize(a: Vec3) Vec3 {
        const l = a.len();
        if (l < 1e-6) return Vec3.init(0.0, 0.0, 1.0);
        return a.scale(1.0 / l);
    }

    pub inline fn lerp(a: Vec3, b: Vec3, t: f32) Vec3 {
        return a.add(b.sub(a).scale(t));
    }
};

pub inline fn clampF32(x: f32, lo: f32, hi: f32) f32 {
    return std.math.clamp(x, lo, hi);
}

pub fn closestPointOnSegment(p: Vec3, a: Vec3, b: Vec3) Vec3 {
    const ab = b.sub(a);
    const denom = ab.lenSq();
    if (denom < 1e-8) return a;
    const t = clampF32(p.sub(a).dot(ab) / denom, 0.0, 1.0);
    return a.add(ab.scale(t));
}

pub fn closestPointOnAABB(p: Vec3, bmin: Vec3, bmax: Vec3) Vec3 {
    return .{
        .x = clampF32(p.x, bmin.x, bmax.x),
        .y = clampF32(p.y, bmin.y, bmax.y),
        .z = clampF32(p.z, bmin.z, bmax.z),
    };
}

/// Returns closest distance squared between segment [p0, p1] and segment [q0, q1].
pub fn segmentSegmentDistSq(p0: Vec3, p1: Vec3, q0: Vec3, q1: Vec3) struct { dist_sq: f32, s: f32, t: f32 } {
    const d1 = p1.sub(p0);
    const d2 = q1.sub(q0);
    const r = p0.sub(q0);
    const a = d1.lenSq();
    const e = d2.lenSq();
    const f = d2.dot(r);

    var s: f32 = 0.0;
    var t: f32 = 0.0;

    if (a <= 1e-7 and e <= 1e-7) {
        return .{ .dist_sq = r.lenSq(), .s = 0.0, .t = 0.0 };
    }
    if (a <= 1e-7) {
        t = clampF32(f / e, 0.0, 1.0);
    } else {
        const c = d1.dot(r);
        if (e <= 1e-7) {
            s = clampF32(-c / a, 0.0, 1.0);
        } else {
            const b = d1.dot(d2);
            const denom = a * e - b * b;
            if (denom > 1e-7) {
                s = clampF32((b * f - c * e) / denom, 0.0, 1.0);
            } else {
                s = 0.0;
            }
            t = (b * s + f) / e;
            if (t < 0.0) {
                t = 0.0;
                s = clampF32(-c / a, 0.0, 1.0);
            } else if (t > 1.0) {
                t = 1.0;
                s = clampF32((b - c) / a, 0.0, 1.0);
            }
        }
    }

    const cp = p0.add(d1.scale(s));
    const cq = q0.add(d2.scale(t));
    return .{ .dist_sq = cp.sub(cq).lenSq(), .s = s, .t = t };
}
