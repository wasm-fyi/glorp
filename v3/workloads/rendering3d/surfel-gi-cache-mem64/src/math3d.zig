const std = @import("std");

pub const F32x4 = @Vector(4, f32);
pub const PI: f32 = 3.14159265358979323846;
pub const TAU: f32 = 6.28318530717958647692;
pub const INV_PI: f32 = 0.31830988618379067154;

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn init(x: f32, y: f32, z: f32) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn zero() Vec3 {
        return .{ .x = 0, .y = 0, .z = 0 };
    }

    pub inline fn add(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x + o.x, .y = self.y + o.y, .z = self.z + o.z };
    }

    pub inline fn sub(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x - o.x, .y = self.y - o.y, .z = self.z - o.z };
    }

    pub inline fn mul(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x * o.x, .y = self.y * o.y, .z = self.z * o.z };
    }

    pub inline fn scale(self: Vec3, s: f32) Vec3 {
        return .{ .x = self.x * s, .y = self.y * s, .z = self.z * s };
    }

    pub inline fn dot(self: Vec3, o: Vec3) f32 {
        return self.x * o.x + self.y * o.y + self.z * o.z;
    }

    pub inline fn cross(self: Vec3, o: Vec3) Vec3 {
        return .{
            .x = self.y * o.z - self.z * o.y,
            .y = self.z * o.x - self.x * o.z,
            .z = self.x * o.y - self.y * o.x,
        };
    }

    pub inline fn lenSq(self: Vec3) f32 {
        return self.dot(self);
    }

    pub inline fn len(self: Vec3) f32 {
        return @sqrt(self.lenSq());
    }

    pub inline fn normalize(self: Vec3) Vec3 {
        const l2 = self.lenSq();
        if (l2 > 1e-12) {
            return self.scale(1.0 / @sqrt(l2));
        }
        return .{ .x = 0, .y = 1, .z = 0 };
    }

    pub inline fn toF32x4(self: Vec3, w: f32) F32x4 {
        return .{ self.x, self.y, self.z, w };
    }
};

pub const Onb = struct {
    t: Vec3,
    b: Vec3,
    n: Vec3,

    pub fn fromNormal(n: Vec3) Onb {
        const sign: f32 = if (n.z >= 0.0) 1.0 else -1.0;
        const a = -1.0 / (sign + n.z);
        const b_val = n.x * n.y * a;
        return .{
            .t = Vec3.init(1.0 + sign * n.x * n.x * a, sign * b_val, -sign * n.x),
            .b = Vec3.init(b_val, sign + n.y * n.y * a, -n.y),
            .n = n,
        };
    }

    pub inline fn toWorld(self: Onb, lv: Vec3) Vec3 {
        return self.t.scale(lv.x).add(self.b.scale(lv.y)).add(self.n.scale(lv.z));
    }
};

pub const Pcg32 = struct {
    state: u64,
    inc: u64,

    pub fn init(seed: u64, seq: u64) Pcg32 {
        var r = Pcg32{ .state = 0, .inc = (seq << 1) | 1 };
        _ = r.nextU32();
        r.state +%= seed;
        _ = r.nextU32();
        return r;
    }

    pub fn nextU32(self: *Pcg32) u32 {
        const old = self.state;
        self.state = old *% 6364136223846793005 +% self.inc;
        const xorshifted: u32 = @truncate(((old >> 18) ^ old) >> 27);
        const rot: u5 = @truncate(old >> 59);
        return std.math.rotr(u32, xorshifted, rot);
    }

    pub fn nextF32(self: *Pcg32) f32 {
        return @as(f32, @floatFromInt(self.nextU32() >> 8)) * (1.0 / 16777216.0);
    }
};

pub fn tonemapU8(v_in: f32) u8 {
    const x = @max(v_in, 0.0);
    const num = x * (2.51 * x + 0.03);
    const den = x * (2.43 * x + 0.59) + 0.14;
    const y = std.math.clamp(num / den, 0.0, 1.0);
    const g = @sqrt(y);
    return @intFromFloat(std.math.clamp(g * 255.0 + 0.5, 0.0, 255.0));
}
