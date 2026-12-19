const std = @import("std");

pub const Vec4 = @Vector(4, f32);
pub const Vec3 = @Vector(3, f32);

pub const FrustumCamera = struct {
    pos: Vec4,
    forward: Vec4,
    right: Vec4,
    up: Vec4,
    near_z: f32,
    far_z: f32,
    tan_half_fov_y: f32,
    aspect: f32,
};

pub inline fn dot3(a: Vec4, b: Vec4) f32 {
    const p = a * b;
    return p[0] + p[1] + p[2];
}

pub inline fn normalize3(v: Vec4) Vec4 {
    const len_sq = dot3(v, v);
    if (len_sq <= 1e-12) return .{ 0.0, 0.0, 0.0, 0.0 };
    const inv = 1.0 / @sqrt(len_sq);
    return v * @as(Vec4, @splat(inv));
}

pub inline fn cross3(a: Vec4, b: Vec4) Vec4 {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0,
    };
}

pub fn makeCamera(pos: Vec4, target: Vec4, near_z: f32, far_z: f32, fov_y_rad: f32, aspect: f32) FrustumCamera {
    const fwd = normalize3(target - pos);
    const world_up: Vec4 = .{ 0.0, 1.0, 0.0, 0.0 };
    const right = normalize3(cross3(fwd, world_up));
    const up = cross3(right, fwd);
    return .{
        .pos = pos,
        .forward = fwd,
        .right = right,
        .up = up,
        .near_z = near_z,
        .far_z = far_z,
        .tan_half_fov_y = @tan(fov_y_rad * 0.5),
        .aspect = aspect,
    };
}

/// Exponential froxel depth distribution matching standard clustered/froxel pipelines.
pub inline fn sliceToDepth(slice_f: f32, num_slices: f32, near_z: f32, far_z: f32) f32 {
    const ratio = far_z / near_z;
    return near_z * std.math.pow(f32, ratio, slice_f / num_slices);
}

pub inline fn depthToSlice(depth: f32, num_slices: f32, near_z: f32, far_z: f32) f32 {
    const clamped = std.math.clamp(depth, near_z, far_z);
    return num_slices * (@log(clamped / near_z) / @log(far_z / near_z));
}

/// Henyey-Greenstein phase function evaluated simultaneously across 4 cosines via SIMD128.
pub inline fn henyeyGreenstein4(cos_theta4: Vec4, g: f32) Vec4 {
    const inv_4pi: f32 = 1.0 / (4.0 * std.math.pi);
    const g2 = g * g;
    const num: Vec4 = @splat(inv_4pi * (1.0 - g2));
    const one_plus_g2: Vec4 = @splat(1.0 + g2);
    const two_g: Vec4 = @splat(2.0 * g);
    const denom_base = @max(@as(Vec4, @splat(1e-4)), one_plus_g2 - two_g * cos_theta4);
    const denom = denom_base * @sqrt(denom_base);
    return num / denom;
}

/// Scalar Henyey-Greenstein phase function.
pub inline fn henyeyGreenstein(cos_theta: f32, g: f32) f32 {
    const inv_4pi: f32 = 1.0 / (4.0 * std.math.pi);
    const g2 = g * g;
    const denom = @max(1e-4, 1.0 + g2 - 2.0 * g * cos_theta);
    return (inv_4pi * (1.0 - g2)) / (denom * @sqrt(denom));
}
