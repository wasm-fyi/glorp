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

pub inline fn cross3(a: Vec4, b: Vec4) Vec4 {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0,
    };
}

pub inline fn lenSq3(a: Vec4) f32 {
    return dot3(a, a);
}

pub inline fn len3(a: Vec4) f32 {
    return @sqrt(lenSq3(a));
}

pub inline fn norm3(a: Vec4) Vec4 {
    const l2 = lenSq3(a);
    if (l2 > 1e-16) {
        return a * splat3(1.0 / @sqrt(l2));
    }
    return vec3(1.0, 0.0, 0.0);
}

pub inline fn anyPerp(v: Vec4) Vec4 {
    const ax = @abs(v[0]);
    const ay = @abs(v[1]);
    const az = @abs(v[2]);
    const basis = if (ax <= ay and ax <= az)
        vec3(1.0, 0.0, 0.0)
    else if (ay <= az)
        vec3(0.0, 1.0, 0.0)
    else
        vec3(0.0, 0.0, 1.0);
    return norm3(cross3(v, basis));
}

pub const Quat = struct {
    x: f32,
    y: f32,
    z: f32,
    w: f32,

    pub fn fromAxisAngle(axis: Vec4, angle: f32) Quat {
        const n = norm3(axis);
        const half = angle * 0.5;
        const s = @sin(half);
        return .{
            .x = n[0] * s,
            .y = n[1] * s,
            .z = n[2] * s,
            .w = @cos(half),
        };
    }

    pub fn rotate(q: Quat, v: Vec4) Vec4 {
        const qv = vec3(q.x, q.y, q.z);
        const t = cross3(qv, v) * splat3(2.0);
        return v + t * splat3(q.w) + cross3(qv, t);
    }

    pub fn unrotate(q: Quat, v: Vec4) Vec4 {
        const inv = Quat{ .x = -q.x, .y = -q.y, .z = -q.z, .w = q.w };
        return inv.rotate(v);
    }
};

pub inline fn satQuantize(v: f32, scale: f32) i32 {
    const clamped = std.math.clamp(v * scale, -32768.0, 32767.0);
    return @intFromFloat(clamped);
}
