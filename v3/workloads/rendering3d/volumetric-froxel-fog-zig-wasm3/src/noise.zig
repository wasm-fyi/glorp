const math3d = @import("math3d.zig");
const Vec4 = math3d.Vec4;

inline fn hash3(ix: i32, iy: i32, iz: i32) f32 {
    var h: u32 = @bitCast(ix *% 374761393 +% iy *% 668265263 +% iz *% 2147483647);
    h = (h ^ (h >> 13)) *% 1274126177;
    h ^= h >> 16;
    return @as(f32, @floatFromInt(h & 0xFFFF)) / 65535.0;
}

inline fn smoothstep(t: f32) f32 {
    return t * t * (3.0 - 2.0 * t);
}

inline fn lerp(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

pub fn valueNoise3D(x: f32, y: f32, z: f32) f32 {
    const fx = @floor(x);
    const fy = @floor(y);
    const fz = @floor(z);
    const ix: i32 = @intFromFloat(fx);
    const iy: i32 = @intFromFloat(fy);
    const iz: i32 = @intFromFloat(fz);

    const tx = smoothstep(x - fx);
    const ty = smoothstep(y - fy);
    const tz = smoothstep(z - fz);

    const c000 = hash3(ix, iy, iz);
    const c100 = hash3(ix + 1, iy, iz);
    const c010 = hash3(ix, iy + 1, iz);
    const c110 = hash3(ix + 1, iy + 1, iz);
    const c001 = hash3(ix, iy, iz + 1);
    const c101 = hash3(ix + 1, iy, iz + 1);
    const c011 = hash3(ix, iy + 1, iz + 1);
    const c111 = hash3(ix + 1, iy + 1, iz + 1);

    const x00 = lerp(c000, c100, tx);
    const x10 = lerp(c010, c110, tx);
    const x01 = lerp(c001, c101, tx);
    const x11 = lerp(c011, c111, tx);

    const y0 = lerp(x00, x10, ty);
    const y1 = lerp(x01, x11, ty);
    return lerp(y0, y1, tz);
}

/// Evaluate heterogeneous atmospheric + localized fog density at world position.
pub fn sampleFogMedium(pos: Vec4, time_offset: f32) struct { sigma_t: f32, albedo: Vec4 } {
    const px = pos[0];
    const py = pos[1];
    const pz = pos[2];

    // Exponential height fog layer
    const height_falloff = @exp(-@max(0.0, py + 1.0) * 0.24);
    const n1 = valueNoise3D(px * 0.16 + time_offset, py * 0.22, pz * 0.16 - time_offset * 0.5);
    const n2 = valueNoise3D(px * 0.34, py * 0.40 + 3.1, pz * 0.34) * 0.5;
    const fbm = (n1 + n2) * 0.6666667;

    var density: f32 = 0.012 + 0.055 * height_falloff * (0.45 + 0.75 * fbm);

    // Localized dense mist pocket near valley center
    const dx = px - 1.5;
    const dy = py - 0.6;
    const dz = pz - 12.0;
    const dist2 = dx * dx + dy * dy * 2.5 + dz * dz;
    if (dist2 < 36.0) {
        const w = 1.0 - dist2 / 36.0;
        density += 0.095 * w * w * (0.6 + 0.4 * n1);
    }

    // Warm-tinted forward scattering albedo
    const albedo: Vec4 = .{ 0.86, 0.90, 0.96, 0.0 };
    return .{ .sigma_t = density, .albedo = albedo };
}
