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

    pub inline fn mul(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x * b.x, .y = a.y * b.y, .z = a.z * b.z };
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

    pub inline fn length(a: Vec3) f32 {
        return @sqrt(a.dot(a));
    }

    pub inline fn normalize(a: Vec3) Vec3 {
        const len = a.length();
        if (len < 1e-8) return .{ .x = 0.0, .y = 1.0, .z = 0.0 };
        return a.scale(1.0 / len);
    }

    pub inline fn absV(a: Vec3) Vec3 {
        return .{ .x = @abs(a.x), .y = @abs(a.y), .z = @abs(a.z) };
    }

    pub inline fn maxS(a: Vec3, s: f32) Vec3 {
        return .{ .x = @max(a.x, s), .y = @max(a.y, s), .z = @max(a.z, s) };
    }

    pub inline fn reflect(v: Vec3, n: Vec3) Vec3 {
        return v.sub(n.scale(2.0 * v.dot(n)));
    }

    pub inline fn lerp(a: Vec3, b: Vec3, t: f32) Vec3 {
        return .{
            .x = a.x + (b.x - a.x) * t,
            .y = a.y + (b.y - a.y) * t,
            .z = a.z + (b.z - a.z) * t,
        };
    }

    pub inline fn rotY(p: Vec3, angle: f32) Vec3 {
        const c = @cos(angle);
        const s = @sin(angle);
        return .{
            .x = c * p.x + s * p.z,
            .y = p.y,
            .z = -s * p.x + c * p.z,
        };
    }

    pub inline fn rotX(p: Vec3, angle: f32) Vec3 {
        const c = @cos(angle);
        const s = @sin(angle);
        return .{
            .x = p.x,
            .y = c * p.y - s * p.z,
            .z = s * p.y + c * p.z,
        };
    }
};
