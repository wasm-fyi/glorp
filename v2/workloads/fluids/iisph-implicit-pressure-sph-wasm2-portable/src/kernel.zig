const std = @import("std");
const types = @import("types.zig");

const H = types.H;
const INV_H = types.INV_H;
const SIGMA3: f32 = 8.0 / (std.math.pi * H * H * H);
const GRAD_COEFF: f32 = 48.0 / (std.math.pi * H * H * H * H);

pub const GradW = struct {
    x: f32,
    y: f32,
    z: f32,
};

/// 3D Cubic Spline SPH kernel W(r, h) with compact support r <= h.
pub inline fn cubicSplineW(r: f32) f32 {
    const q = r * INV_H;
    if (q >= 1.0) return 0.0;
    if (q <= 0.5) {
        const q2 = q * q;
        return SIGMA3 * (6.0 * (q2 * q - q2) + 1.0);
    } else {
        const omq = 1.0 - q;
        return SIGMA3 * (2.0 * omq * omq * omq);
    }
}

/// 3D Cubic Spline SPH kernel gradient grad_i W(x_i - x_j, h).
/// (dx, dy, dz) = (x_i - x_j).
pub inline fn cubicSplineGradW(dx: f32, dy: f32, dz: f32, r: f32) GradW {
    if (r <= 1.0e-7 or r >= H) return .{ .x = 0.0, .y = 0.0, .z = 0.0 };
    const q = r * INV_H;
    var factor: f32 = 0.0;
    if (q <= 0.5) {
        factor = GRAD_COEFF * q * (3.0 * q - 2.0) / r;
    } else {
        const omq = 1.0 - q;
        factor = -GRAD_COEFF * omq * omq / r;
    }
    return .{
        .x = factor * dx,
        .y = factor * dy,
        .z = factor * dz,
    };
}

/// Self-density W(0, h) for particle i's own contribution.
pub inline fn wZero() f32 {
    return SIGMA3;
}

/// Vectorized 4-wide dot product accumulation helper for CSR neighbor sweeps.
pub inline fn dot4Accum(
    ax: types.Vec4f,
    ay: types.Vec4f,
    az: types.Vec4f,
    bx: types.Vec4f,
    by: types.Vec4f,
    bz: types.Vec4f,
) f32 {
    const d = ax * bx + ay * by + az * bz;
    return @reduce(.Add, d);
}
