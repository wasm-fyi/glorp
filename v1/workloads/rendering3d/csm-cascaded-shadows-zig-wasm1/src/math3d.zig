const std = @import("std");

pub const F32x4 = @Vector(4, f32);
pub const I32x4 = @Vector(4, i32);

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn new(x: f32, y: f32, z: f32) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub inline fn mul(a: Vec3, s: f32) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub inline fn mulVec(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x * b.x, .y = a.y * b.y, .z = a.z * b.z };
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

    pub inline fn norm(a: Vec3) Vec3 {
        const l2 = dot(a, a);
        if (l2 < 1e-12) return Vec3.new(0.0, 1.0, 0.0);
        return mul(a, 1.0 / @sqrt(l2));
    }
};

pub const Camera = struct {
    pos: Vec3,
    forward: Vec3,
    right: Vec3,
    up: Vec3,
    near_z: f32,
    far_z: f32,
    tan_half_fov: f32,
    aspect: f32,

    pub fn init(pos: Vec3, target: Vec3, fov_deg: f32, aspect: f32, near_z: f32, far_z: f32) Camera {
        const fwd = Vec3.sub(target, pos).norm();
        const right = Vec3.cross(fwd, Vec3.new(0.0, 1.0, 0.0)).norm();
        const up = Vec3.cross(right, fwd);
        const rad = fov_deg * (std.math.pi / 180.0);
        return .{
            .pos = pos,
            .forward = fwd,
            .right = right,
            .up = up,
            .near_z = near_z,
            .far_z = far_z,
            .tan_half_fov = @tan(0.5 * rad),
            .aspect = aspect,
        };
    }

    pub fn frustumCornerWorld(self: Camera, ndc_x: f32, ndc_y: f32, view_depth: f32) Vec3 {
        const h = view_depth * self.tan_half_fov;
        const w = h * self.aspect;
        return self.pos
            .add(self.forward.mul(view_depth))
            .add(self.right.mul(ndc_x * w))
            .add(self.up.mul(ndc_y * h));
    }

    pub inline fn viewDepth(self: Camera, p: Vec3) f32 {
        return Vec3.dot(Vec3.sub(p, self.pos), self.forward);
    }
};

pub inline fn clampf(x: f32, lo: f32, hi: f32) f32 {
    return @min(hi, @max(lo, x));
}
