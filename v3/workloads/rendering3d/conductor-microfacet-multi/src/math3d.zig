const std = @import("std");

pub const F32x4 = @Vector(4, f32);
pub const U32x4 = @Vector(4, u32);

pub const PI: f32 = 3.14159265358979323846;
pub const INV_PI: f32 = 1.0 / PI;
pub const SQRT_2: f32 = 1.41421356237309504880;
pub const INV_SQRT_2PI: f32 = 0.39894228040143267794;

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn init(x: f32, y: f32, z: f32) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn zero() Vec3 {
        return .{ .x = 0.0, .y = 0.0, .z = 0.0 };
    }

    pub inline fn splat(v: f32) Vec3 {
        return .{ .x = v, .y = v, .z = v };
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

    pub inline fn neg(self: Vec3) Vec3 {
        return .{ .x = -self.x, .y = -self.y, .z = -self.z };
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
        return @sqrt(self.dot(self));
    }

    pub inline fn normalize(self: Vec3) Vec3 {
        const l = self.len();
        if (l > 1e-12) {
            return self.scale(1.0 / l);
        }
        return .{ .x = 0.0, .y = 0.0, .z = 1.0 };
    }

    pub inline fn clamp01(self: Vec3) Vec3 {
        return .{
            .x = std.math.clamp(self.x, 0.0, 1.0),
            .y = std.math.clamp(self.y, 0.0, 1.0),
            .z = std.math.clamp(self.z, 0.0, 1.0),
        };
    }
};

pub const ONB = struct {
    t: Vec3,
    b: Vec3,
    n: Vec3,

    // Duff et al. (2017) branchless orthonormal basis
    pub fn fromNormal(n_in: Vec3) ONB {
        const n = n_in.normalize();
        const sign: f32 = if (n.z >= 0.0) 1.0 else -1.0;
        const a = -1.0 / (sign + n.z);
        const bv = n.x * n.y * a;
        const t = Vec3.init(1.0 + sign * n.x * n.x * a, sign * bv, -sign * n.x);
        const b = Vec3.init(bv, sign + n.y * n.y * a, -n.y);
        return .{ .t = t, .b = b, .n = n };
    }

    pub inline fn toLocal(self: ONB, w: Vec3) Vec3 {
        return Vec3.init(w.dot(self.t), w.dot(self.b), w.dot(self.n));
    }

    pub inline fn toWorld(self: ONB, w: Vec3) Vec3 {
        return self.t.scale(w.x).add(self.b.scale(w.y)).add(self.n.scale(w.z));
    }
};

pub const Rng = struct {
    state: u64,

    pub fn init(seed: u64) Rng {
        return .{ .state = seed ^ 0x9E3779B97F4A7C15 };
    }

    pub inline fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9E3779B97F4A7C15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
        z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
        return z ^ (z >> 31);
    }

    pub inline fn nextF32(self: *Rng) f32 {
        const u = @as(u32, @truncate(self.nextU64() >> 40));
        return @as(f32, @floatFromInt(u)) * (1.0 / 16777216.0);
    }

    pub inline fn nextF32Open(self: *Rng) f32 {
        return std.math.clamp(self.nextF32(), 1e-6, 0.999999);
    }
};

/// Abramowitz & Stegun 7.1.26 rational approximation for erf(x), max error 1.5e-7
pub fn erf(x: f32) f32 {
    const sign: f32 = if (x < 0.0) -1.0 else 1.0;
    const ax = @abs(x);
    const t = 1.0 / (1.0 + 0.3275911 * ax);
    const y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * @exp(-ax * ax);
    return sign * y;
}

/// Giles (2010) / Heitz (2016) erfinv(x) polynomial approximation for [-1, 1]
pub fn erfinv(x_in: f32) f32 {
    const x = std.math.clamp(x_in, -0.999999, 0.999999);
    var w = -@log((1.0 - x) * (1.0 + x));
    var p: f32 = 0.0;
    if (w < 5.0) {
        w = w - 2.5;
        p = 2.81022636e-08;
        p = 3.43273939e-07 + p * w;
        p = -3.5233877e-06 + p * w;
        p = -4.39150654e-06 + p * w;
        p = 0.00021858087 + p * w;
        p = -0.00125372503 + p * w;
        p = -0.00417768164 + p * w;
        p = 0.246640727 + p * w;
        p = 1.50140941 + p * w;
    } else {
        w = @sqrt(w) - 3.0;
        p = -0.000200214257;
        p = 0.000100950558 + p * w;
        p = 0.00134934322 + p * w;
        p = -0.00367342844 + p * w;
        p = 0.00573950773 + p * w;
        p = -0.0076224613 + p * w;
        p = 0.00943887047 + p * w;
        p = 1.00167406 + p * w;
        p = 2.83297682 + p * w;
    }
    return p * x;
}

/// 4-lane SIMD batch conductor Fresnel / clamping helper
pub inline fn clampVec4(v: F32x4, lo: f32, hi: f32) F32x4 {
    const vlo: F32x4 = @splat(lo);
    const vhi: F32x4 = @splat(hi);
    return @min(@max(v, vlo), vhi);
}
