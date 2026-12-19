const std = @import("std");

pub const F64x2 = @Vector(2, f64);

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
        return @mulAdd(f64, a.x, b.x, a.y * b.y);
    }

    pub inline fn cross(a: Vec2, b: Vec2) f64 {
        return @mulAdd(f64, a.x, b.y, -a.y * b.x);
    }

    pub inline fn normSq(a: Vec2) f64 {
        return dot(a, a);
    }

    pub inline fn norm(a: Vec2) f64 {
        return @sqrt(normSq(a));
    }

    pub inline fn toSimd(a: Vec2) F64x2 {
        return .{ a.x, a.y };
    }

    pub inline fn fromSimd(v: F64x2) Vec2 {
        return .{ .x = v[0], .y = v[1] };
    }
};

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,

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
        return @mulAdd(f64, a.x, b.x, @mulAdd(f64, a.y, b.y, a.z * b.z));
    }

    pub inline fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = @mulAdd(f64, a.y, b.z, -a.z * b.y),
            .y = @mulAdd(f64, a.z, b.x, -a.x * b.z),
            .z = @mulAdd(f64, a.x, b.y, -a.y * b.x),
        };
    }

    pub inline fn normSq(a: Vec3) f64 {
        return dot(a, a);
    }

    pub inline fn norm(a: Vec3) f64 {
        return @sqrt(normSq(a));
    }
};

/// 2x2 row-major matrix:
/// [ m00  m01 ]
/// [ m10  m11 ]
pub const Mat2 = struct {
    m00: f64,
    m01: f64,
    m10: f64,
    m11: f64,

    pub inline fn identity() Mat2 {
        return .{ .m00 = 1.0, .m01 = 0.0, .m10 = 0.0, .m11 = 1.0 };
    }

    pub inline fn det(m: Mat2) f64 {
        return @mulAdd(f64, m.m00, m.m11, -m.m01 * m.m10);
    }

    pub inline fn mulVec(m: Mat2, v: Vec2) Vec2 {
        const col0: F64x2 = .{ m.m00, m.m10 };
        const col1: F64x2 = .{ m.m01, m.m11 };
        const vx: F64x2 = @splat(v.x);
        const vy: F64x2 = @splat(v.y);
        const res = @mulAdd(F64x2, col0, vx, col1 * vy);
        return Vec2.fromSimd(res);
    }

    pub inline fn mul(a: Mat2, b: Mat2) Mat2 {
        return .{
            .m00 = @mulAdd(f64, a.m00, b.m00, a.m01 * b.m10),
            .m01 = @mulAdd(f64, a.m00, b.m01, a.m01 * b.m11),
            .m10 = @mulAdd(f64, a.m10, b.m00, a.m11 * b.m10),
            .m11 = @mulAdd(f64, a.m10, b.m01, a.m11 * b.m11),
        };
    }

    pub inline fn transpose(m: Mat2) Mat2 {
        return .{ .m00 = m.m00, .m01 = m.m10, .m10 = m.m01, .m11 = m.m11 };
    }

    pub inline fn frobSqDiff(a: Mat2, b: Mat2) f64 {
        const r0 = F64x2{ a.m00 - b.m00, a.m01 - b.m01 };
        const r1 = F64x2{ a.m10 - b.m10, a.m11 - b.m11 };
        const sq = @mulAdd(F64x2, r0, r0, r1 * r1);
        return sq[0] + sq[1];
    }
};

pub const Svd2x2 = struct {
    u: Mat2,
    v: Mat2,
    s1: f64, // largest singular value (>= 0)
    s2: f64, // signed second singular value (negative if det(M) < 0)
    rot: Mat2, // closest proper rotation R in SO(2) (det(R) == +1)
};

/// Analytical 2x2 SVD + closest SO(2) rotation (Liu et al. 2008 / Blinn-McAdams method).
/// Decomposes M = U * diag(s1, s2) * V^T with U, V in SO(2) and s1 >= |s2|.
/// Because both U and V are proper rotations (det = +1), R = U * V^T is guaranteed in SO(2)
/// and is the exact global minimizer of ||M - R||_F over R in SO(2) whenever s1 + s2 >= 0,
/// and for flipped triangles (det < 0, s2 < 0) R = U * diag(1, 1) * V^T still has det(R) = +1
/// and minimizes ||M - R||_F over SO(2)!
pub fn svd2x2(m: Mat2) Svd2x2 {
    const e = 0.5 * (m.m00 + m.m11);
    const f = 0.5 * (m.m00 - m.m11);
    const g = 0.5 * (m.m10 + m.m01);
    const h = 0.5 * (m.m10 - m.m01);

    const q = @sqrt(@mulAdd(f64, e, e, h * h));
    const r = @sqrt(@mulAdd(f64, f, f, g * g));

    const s1 = q + r;
    const s2 = q - r;

    // Angles: a1 = atan2(g, f), a2 = atan2(h, e)
    // theta_u = (a2 + a1) / 2, theta_v = (a2 - a1) / 2
    // Notice R = U * V^T = Rot(theta_u - theta_v) = Rot(a1)? Wait:
    // Let's verify: M = Rot(theta_u) * diag(s1, s2) * Rot(theta_v)^T:
    //   m00 = s1*cu*cv + s2*su*sv = q*cos(tu-tv) + r*cos(tu+tv)
    //   m11 = s1*su*sv + s2*cu*cv = q*cos(tu-tv) - r*cos(tu+tv)
    //   m10 = s1*su*cv - s2*cu*sv = q*sin(tu-tv) + r*sin(tu+tv)
    //   m01 = -s1*cu*sv + s2*su*cv = -q*sin(tu-tv) + r*sin(tu+tv)
    // Thus:
    //   e = q * cos(tu - tv), h = q * sin(tu - tv)  => tu - tv = atan2(h, e) = a2
    //   f = r * cos(tu + tv), g = r * sin(tu + tv)  => tu + tv = atan2(g, f) = a1
    // Therefore:
    //   tu = 0.5 * (a1 + a2)
    //   tv = 0.5 * (a1 - a2)
    //   R = U * V^T = Rot(tu - tv) = Rot(a2) = [ cos(a2)  -sin(a2); sin(a2)  cos(a2) ]
    // And cos(a2) = e / q, sin(a2) = h / q!
    const a1 = if (r > 1e-15) std.math.atan2(g, f) else 0.0;
    const a2 = if (q > 1e-15) std.math.atan2(h, e) else 0.0;

    const tu = 0.5 * (a1 + a2);
    const tv = 0.5 * (a1 - a2);

    const cu = @cos(tu);
    const su = @sin(tu);
    const cv = @cos(tv);
    const sv = @sin(tv);

    const u = Mat2{ .m00 = cu, .m01 = -su, .m10 = su, .m11 = cu };
    const v = Mat2{ .m00 = cv, .m01 = -sv, .m10 = sv, .m11 = cv };

    // Proper rotation R = U * V^T in SO(2):
    const rot = if (q > 1e-15) blk: {
        const inv_q = 1.0 / q;
        const cr = e * inv_q;
        const sr = h * inv_q;
        break :blk Mat2{ .m00 = cr, .m01 = -sr, .m10 = sr, .m11 = cr };
    } else Mat2.identity();

    return .{
        .u = u,
        .v = v,
        .s1 = s1,
        .s2 = s2,
        .rot = rot,
    };
}
