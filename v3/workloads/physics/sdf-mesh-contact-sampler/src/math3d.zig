const std = @import("std");

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn zero() Vec3 {
        return .{ .x = 0, .y = 0, .z = 0 };
    }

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

    pub inline fn normSq(a: Vec3) f32 {
        return a.x * a.x + a.y * a.y + a.z * a.z;
    }

    pub inline fn norm(a: Vec3) f32 {
        return @sqrt(a.normSq());
    }

    pub inline fn normalized(a: Vec3) Vec3 {
        const n = a.norm();
        if (n > 1.0e-7) {
            return a.scale(1.0 / n);
        }
        return .{ .x = 0, .y = 1, .z = 0 };
    }
};

pub const Quat = struct {
    w: f32,
    x: f32,
    y: f32,
    z: f32,

    pub fn identity() Quat {
        return .{ .w = 1, .x = 0, .y = 0, .z = 0 };
    }

    pub fn normalized(q: Quat) Quat {
        const n = @sqrt(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z);
        if (n > 1.0e-7) {
            const inv = 1.0 / n;
            return .{ .w = q.w * inv, .x = q.x * inv, .y = q.y * inv, .z = q.z * inv };
        }
        return identity();
    }

    pub fn integrate(q: Quat, omega: Vec3, dt: f32) Quat {
        const hdt = 0.5 * dt;
        const dw = -q.x * omega.x - q.y * omega.y - q.z * omega.z;
        const dx = q.w * omega.x + q.y * omega.z - q.z * omega.y;
        const dy = q.w * omega.y - q.x * omega.z + q.z * omega.x;
        const dz = q.w * omega.z + q.x * omega.y - q.y * omega.x;
        return normalized(.{
            .w = q.w + dw * hdt,
            .x = q.x + dx * hdt,
            .y = q.y + dy * hdt,
            .z = q.z + dz * hdt,
        });
    }

    pub fn rotateVec(q: Quat, v: Vec3) Vec3 {
        const u = Vec3.init(q.x, q.y, q.z);
        const t = u.cross(v).scale(2.0);
        return v.add(t.scale(q.w)).add(u.cross(t));
    }
};

pub const SplitMix64 = struct {
    state: u64,

    pub fn init(seed: u64) SplitMix64 {
        return .{ .state = seed };
    }

    pub fn nextU64(self: *SplitMix64) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn nextF32(self: *SplitMix64, lo: f32, hi: f32) f32 {
        const u = self.nextU64() >> 40;
        const t = @as(f32, @floatFromInt(u)) / 16777216.0;
        return lo + (hi - lo) * t;
    }
};
