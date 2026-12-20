const std = @import("std");

pub const Vec4 = @Vector(4, f32);

pub inline fn vec3(x: f32, y: f32, z: f32) Vec4 {
    return .{ x, y, z, 0.0 };
}

pub inline fn splat3(s: f32) Vec4 {
    return .{ s, s, s, 0.0 };
}

pub inline fn dot3(a: Vec4, b: Vec4) f32 {
    const p = a * b;
    return p[0] + p[1] + p[2];
}

pub inline fn lenSq3(v: Vec4) f32 {
    return dot3(v, v);
}

pub inline fn len3(v: Vec4) f32 {
    return @sqrt(lenSq3(v));
}

pub inline fn norm3(v: Vec4) Vec4 {
    const l2 = lenSq3(v);
    if (l2 <= 1e-12) return vec3(0.0, 1.0, 0.0);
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
    x: f32,
    y: f32,
    z: f32,
    w: f32,

    pub fn fromAxisAngle(axis: Vec4, angle: f32) Quat {
        const n = norm3(axis);
        const half = angle * 0.5;
        const s = std.math.sin(half);
        return .{
            .x = n[0] * s,
            .y = n[1] * s,
            .z = n[2] * s,
            .w = std.math.cos(half),
        };
    }

    pub fn rotateVec(q: Quat, v: Vec4) Vec4 {
        const u = vec3(q.x, q.y, q.z);
        const s = q.w;
        const uv = dot3(u, v);
        const uu = dot3(u, u);
        return u * splat3(2.0 * uv) + v * splat3(s * s - uu) + cross3(u, v) * splat3(2.0 * s);
    }
};

pub const Transform = struct {
    pos: Vec4,
    rot: Quat,

    pub inline fn applyPoint(self: Transform, p: Vec4) Vec4 {
        return self.pos + self.rot.rotateVec(p);
    }

    pub inline fn applyDir(self: Transform, d: Vec4) Vec4 {
        return self.rot.rotateVec(d);
    }
};
