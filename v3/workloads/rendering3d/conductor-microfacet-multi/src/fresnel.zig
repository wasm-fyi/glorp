const std = @import("std");
const m = @import("math3d.zig");

const Vec3 = m.Vec3;
const F32x4 = m.F32x4;

pub const MaterialKind = enum(u8) {
    perfect_mirror = 0, // White-furnace reference conductor (F = 1)
    conductor = 1, // Complex IOR metal (Au, Cu, Al, Ti, Cr)
    dielectric = 2, // Rough glass / quartz (real IOR eta)
};

pub const MicrofacetMaterial = struct {
    kind: MaterialKind,
    alpha_x: f32,
    alpha_y: f32,
    // RGB representative complex IOR (eta, k) for conductors, or (eta_t, 0) for dielectrics
    eta: Vec3,
    k: Vec3,
    // 4-wavelength spectral sample (630nm, 555nm, 490nm, 435nm) for SIMD spectral Fresnel
    eta4: F32x4,
    k4: F32x4,
};

/// Exact polarized conductor Fresnel reflectance for 4 spectral wavelengths simultaneously
pub fn fresnelConductorSimd4(cos_theta_i: f32, eta: F32x4, k: F32x4) F32x4 {
    const cos_i = std.math.clamp(@abs(cos_theta_i), 1e-5, 1.0);
    const vcos: F32x4 = @splat(cos_i);
    const cos2 = vcos * vcos;
    const sin2 = @as(F32x4, @splat(1.0)) - cos2;

    const eta2 = eta * eta;
    const k2 = k * k;

    const t0 = eta2 - k2 - sin2;
    const a2plusb2 = @sqrt(@max(t0 * t0 + @as(F32x4, @splat(4.0)) * eta2 * k2, @as(F32x4, @splat(1e-12))));
    const t1 = a2plusb2 + cos2;
    const a = @sqrt(@max(@as(F32x4, @splat(0.5)) * (a2plusb2 + t0), @as(F32x4, @splat(1e-12))));
    const t2 = @as(F32x4, @splat(2.0)) * vcos * a;
    const rs = (t1 - t2) / @max(t1 + t2, @as(F32x4, @splat(1e-8)));

    const t3 = cos2 * a2plusb2 + sin2 * sin2;
    const t4 = t2 * sin2;
    const rp = rs * (t3 - t4) / @max(t3 + t4, @as(F32x4, @splat(1e-8)));

    return m.clampVec4(@as(F32x4, @splat(0.5)) * (rs + rp), 0.0, 1.0);
}

/// Exact RGB conductor Fresnel reflectance
pub inline fn fresnelConductorRgb(cos_theta_i: f32, eta: Vec3, k: Vec3) Vec3 {
    const f4 = fresnelConductorSimd4(
        cos_theta_i,
        F32x4{ eta.x, eta.y, eta.z, eta.y },
        F32x4{ k.x, k.y, k.z, k.y },
    );
    return Vec3.init(f4[0], f4[1], f4[2]);
}

/// Exact unpolarized dielectric Fresnel reflectance (handles total internal reflection)
pub fn fresnelDielectric(cos_theta_i_in: f32, eta_i_in: f32, eta_t_in: f32) struct { f: f32, refracted: bool, cos_t: f32, eta: f32 } {
    var cos_i = cos_theta_i_in;
    var eta_i = eta_i_in;
    var eta_t = eta_t_in;
    if (cos_i < 0.0) {
        const tmp = eta_i;
        eta_i = eta_t;
        eta_t = tmp;
        cos_i = -cos_i;
    }
    const eta = eta_i / eta_t;
    const sin2_t = eta * eta * @max(0.0, 1.0 - cos_i * cos_i);
    if (sin2_t >= 1.0) {
        return .{ .f = 1.0, .refracted = false, .cos_t = 0.0, .eta = eta };
    }
    const cos_t = @sqrt(@max(0.0, 1.0 - sin2_t));
    const r_par = (eta_t * cos_i - eta_i * cos_t) / @max(eta_t * cos_i + eta_i * cos_t, 1e-8);
    const r_perp = (eta_i * cos_i - eta_t * cos_t) / @max(eta_i * cos_i + eta_t * cos_t, 1e-8);
    const f = 0.5 * (r_par * r_par + r_perp * r_perp);
    return .{ .f = std.math.clamp(f, 0.0, 1.0), .refracted = true, .cos_t = cos_t, .eta = eta };
}

pub fn makeMaterialPreset(idx: usize) MicrofacetMaterial {
    return switch (idx) {
        // 0: Brushed Gold (anisotropic conductor, Johnson & Christy 1972 IOR)
        0 => .{
            .kind = .conductor,
            .alpha_x = 0.22,
            .alpha_y = 0.65,
            .eta = Vec3.init(0.183, 0.421, 1.373),
            .k = Vec3.init(3.422, 2.346, 1.770),
            .eta4 = F32x4{ 0.165, 0.365, 0.940, 1.480 },
            .k4 = F32x4{ 3.490, 2.520, 1.840, 1.720 },
        },
        // 1: Rough Copper (isotropic very rough conductor, heavy multi-scattering)
        1 => .{
            .kind = .conductor,
            .alpha_x = 0.58,
            .alpha_y = 0.58,
            .eta = Vec3.init(0.271, 0.677, 1.316),
            .k = Vec3.init(3.609, 2.625, 2.292),
            .eta4 = F32x4{ 0.240, 0.640, 1.150, 1.360 },
            .k4 = F32x4{ 3.680, 2.640, 2.380, 2.220 },
        },
        // 2: Matte Aluminum (extreme roughness alpha=0.82)
        2 => .{
            .kind = .conductor,
            .alpha_x = 0.82,
            .alpha_y = 0.82,
            .eta = Vec3.init(1.440, 0.960, 0.610),
            .k = Vec3.init(7.550, 6.620, 5.420),
            .eta4 = F32x4{ 1.460, 0.980, 0.720, 0.570 },
            .k4 = F32x4{ 7.580, 6.640, 5.950, 5.260 },
        },
        // 3: Anodized Titanium (medium roughness)
        3 => .{
            .kind = .conductor,
            .alpha_x = 0.38,
            .alpha_y = 0.38,
            .eta = Vec3.init(2.740, 2.540, 2.260),
            .k = Vec3.init(3.810, 3.430, 3.040),
            .eta4 = F32x4{ 2.760, 2.550, 2.360, 2.210 },
            .k4 = F32x4{ 3.840, 3.450, 3.210, 2.980 },
        },
        // 4: Frosted Crown Glass (rough dielectric, eta = 1.52)
        4 => .{
            .kind = .dielectric,
            .alpha_x = 0.48,
            .alpha_y = 0.48,
            .eta = Vec3.init(1.515, 1.520, 1.531),
            .k = Vec3.zero(),
            .eta4 = F32x4{ 1.515, 1.520, 1.525, 1.533 },
            .k4 = F32x4{ 0.0, 0.0, 0.0, 0.0 },
        },
        // 5: White-furnace reference perfect conductor
        else => .{
            .kind = .perfect_mirror,
            .alpha_x = 0.75,
            .alpha_y = 0.75,
            .eta = Vec3.splat(1.0),
            .k = Vec3.splat(100.0),
            .eta4 = F32x4{ 1.0, 1.0, 1.0, 1.0 },
            .k4 = F32x4{ 100.0, 100.0, 100.0, 100.0 },
        },
    };
}
