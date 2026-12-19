const std = @import("std");
const noise3d = @import("noise3d.zig");

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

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
    pub inline fn norm(a: Vec3) Vec3 {
        const l2 = a.dot(a);
        if (l2 <= 1e-12) return .{ .x = 0.0, .y = 1.0, .z = 0.0 };
        const inv = 1.0 / @sqrt(l2);
        return a.scale(inv);
    }
};

pub const CLOUD_BASE_Y: f32 = 1400.0;
pub const CLOUD_TOP_Y: f32 = 4200.0;

inline fn remap(val: f32, old_min: f32, old_max: f32, new_min: f32, new_max: f32) f32 {
    const t = std.math.clamp((val - old_min) / (old_max - old_min), 0.0, 1.0);
    return new_min + t * (new_max - new_min);
}

pub fn evalWeatherCoverage(x: f32, z: f32, wind_offset: f32) struct { cov: f32, anvil: f32 } {
    const u = (x + wind_offset) * 0.00008 + 0.5;
    const v = (z - wind_offset * 0.4) * 0.00008 + 0.5;
    const c1 = @sin(u * 6.2831853 + 0.4) * @cos(v * 6.2831853 - 0.7);
    const c2 = @sin((u * 2.3 - v * 1.7) * 6.2831853);
    const cov = std.math.clamp(0.48 + 0.28 * c1 + 0.16 * c2, 0.12, 0.94);
    const anvil = std.math.clamp(0.5 + 0.5 * c2, 0.0, 1.0);
    return .{ .cov = cov, .anvil = anvil };
}

pub fn evalCloudDensity(p: Vec3, wind_offset: f32, high_detail: bool) f32 {
    if (p.y < CLOUD_BASE_Y or p.y > CLOUD_TOP_Y) return 0.0;
    const h = (p.y - CLOUD_BASE_Y) / (CLOUD_TOP_Y - CLOUD_BASE_Y);

    // Cumulus vertical height gradient (rounded bottom, billowing top)
    const bot = remap(h, 0.0, 0.14, 0.0, 1.0);
    const top = remap(h, 0.72, 1.0, 1.0, 0.0);
    const height_grad = bot * top;
    if (height_grad <= 0.001) return 0.0;

    const u = (p.x + wind_offset) * 0.00022;
    const v = p.y * 0.00022;
    const w = (p.z - wind_offset * 0.5) * 0.00022;
    const s = noise3d.sampleShape3D(u, v, w);

    const low_freq_fbm = s[1] * 0.625 + s[2] * 0.25 + s[3] * 0.125;
    const base_shape = remap(s[0], -(1.0 - low_freq_fbm), 1.0, 0.0, 1.0) * height_grad;

    const weather = evalWeatherCoverage(p.x, p.z, wind_offset);
    var density = remap(base_shape, 1.0 - weather.cov, 1.0, 0.0, 1.0);
    if (density <= 0.0) return 0.0;

    if (high_detail) {
        const det = noise3d.sampleDetail3D(u * 4.5, v * 4.5, w * 4.5);
        const erode = mixF32(det, 1.0 - det, std.math.clamp(h * 10.0, 0.0, 1.0));
        density = remap(density, erode * 0.24, 1.0, 0.0, 1.0);
    }

    return density * (0.045 + 0.025 * weather.anvil);
}

inline fn mixF32(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

pub fn henyeyGreenstein(cos_theta: f32, g: f32) f32 {
    const g2 = g * g;
    const denom = 1.0 + g2 - 2.0 * g * cos_theta;
    return (1.0 - g2) / (4.0 * 3.14159265 * denom * @sqrt(denom));
}

pub fn dualLobePhase(cos_theta: f32) f32 {
    const fwd = henyeyGreenstein(cos_theta, 0.72);
    const back = henyeyGreenstein(cos_theta, -0.28);
    return mixF32(fwd, back, 0.35);
}
