const std = @import("std");

pub const Vec4 = @Vector(4, f32);

pub inline fn vec3(x: f32, y: f32, z: f32) Vec4 {
    return .{ x, y, z, 0.0 };
}

pub inline fn splat3(s: f32) Vec4 {
    return .{ s, s, s, 0.0 };
}

pub inline fn splat4(s: f32) Vec4 {
    return @splat(s);
}

pub inline fn dot3(a: Vec4, b: Vec4) f32 {
    const p = a * b;
    return p[0] + p[1] + p[2];
}

pub inline fn dot4(a: Vec4, b: Vec4) f32 {
    const p = a * b;
    return p[0] + p[1] + p[2] + p[3];
}

pub inline fn len3(v: Vec4) f32 {
    return @sqrt(dot3(v, v));
}

pub inline fn norm3(v: Vec4) Vec4 {
    const l2 = dot3(v, v);
    if (l2 <= 1e-12) return vec3(1.0, 0.0, 0.0);
    return v * splat3(1.0 / @sqrt(l2));
}

pub inline fn cross3(a: Vec4, b: Vec4) Vec4 {
    const a_yzx = @shuffle(f32, a, a, [4]i32{ 1, 2, 0, 3 });
    const b_zxy = @shuffle(f32, b, b, [4]i32{ 2, 0, 1, 3 });
    const a_zxy = @shuffle(f32, a, a, [4]i32{ 2, 0, 1, 3 });
    const b_yzx = @shuffle(f32, b, b, [4]i32{ 1, 2, 0, 3 });
    var r = a_yzx * b_zxy - a_zxy * b_yzx;
    r[3] = 0.0;
    return r;
}

pub const Quat = struct {
    v: Vec4, // (x, y, z, w)

    pub inline fn identity() Quat {
        return .{ .v = .{ 0.0, 0.0, 0.0, 1.0 } };
    }

    pub inline fn init(x: f32, y: f32, z: f32, w: f32) Quat {
        return .{ .v = .{ x, y, z, w } };
    }

    pub inline fn conj(q: Quat) Quat {
        return .{ .v = .{ -q.v[0], -q.v[1], -q.v[2], q.v[3] } };
    }

    pub inline fn norm(q: Quat) Quat {
        const l2 = dot4(q.v, q.v);
        if (l2 <= 1e-12) return identity();
        return .{ .v = q.v * splat4(1.0 / @sqrt(l2)) };
    }

    pub inline fn mul(a: Quat, b: Quat) Quat {
        const ax = a.v[0];
        const ay = a.v[1];
        const az = a.v[2];
        const aw = a.v[3];
        const bx = b.v[0];
        const by = b.v[1];
        const bz = b.v[2];
        const bw = b.v[3];
        return .{
            .v = .{
                aw * bx + ax * bw + ay * bz - az * by,
                aw * by - ax * bz + ay * bw + az * bx,
                aw * bz + ax * by - ay * bx + az * bw,
                aw * bw - ax * bx - ay * by - az * bz,
            },
        };
    }

    pub fn fromAxisAngle(axis: Vec4, angle: f32) Quat {
        const n = norm3(axis);
        const half = angle * 0.5;
        const s = std.math.sin(half);
        return .{ .v = .{ n[0] * s, n[1] * s, n[2] * s, std.math.cos(half) } };
    }

    pub inline fn rotateVec(q: Quat, p: Vec4) Vec4 {
        const u = vec3(q.v[0], q.v[1], q.v[2]);
        const s = q.v[3];
        const uv = dot3(u, p);
        const uu = dot3(u, u);
        return u * splat3(2.0 * uv) + p * splat3(s * s - uu) + cross3(u, p) * splat3(2.0 * s);
    }

    pub inline fn integrate(q: Quat, omega: Vec4, dt: f32) Quat {
        const wq = init(omega[0], omega[1], omega[2], 0.0);
        const dq = wq.mul(q);
        return norm(.{ .v = q.v + dq.v * splat4(0.5 * dt) });
    }
};

pub const SwingTwist = struct {
    swing: Quat,
    twist: Quat,
};

/// Decomposes q = swing * twist around unit twist_axis.
pub fn swingTwistDecomposition(q_in: Quat, twist_axis: Vec4) SwingTwist {
    const q = if (q_in.v[3] < 0.0) Quat{ .v = -q_in.v } else q_in;
    const ra = vec3(q.v[0], q.v[1], q.v[2]);
    const p = twist_axis * splat3(dot3(ra, twist_axis));
    const twist_len2 = dot3(p, p) + q.v[3] * q.v[3];
    const twist = if (twist_len2 > 1e-10)
        Quat.norm(Quat.init(p[0], p[1], p[2], q.v[3]))
    else
        Quat.identity();
    const swing = Quat.norm(q.mul(twist.conj()));
    return .{ .swing = swing, .twist = twist };
}
