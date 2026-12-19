const std = @import("std");
const nurbs = @import("nurbs.zig");

const Vec4 = nurbs.Vec4;
const NurbsSurface = nurbs.NurbsSurface;

inline fn makeH(x: f64, y: f64, z: f64, w: f64) Vec4 {
    return .{ w * x, w * y, w * z, w };
}

/// Exact NURBS sphere of radius R using 9x5 biquadratic rational control net.
pub fn buildSphere(allocator: std.mem.Allocator, radius: f64) !NurbsSurface {
    const nu: usize = 9;
    const nv: usize = 5;
    const p: usize = 2;
    const q: usize = 2;

    const ku = try allocator.dupe(f64, &[_]f64{
        0.0, 0.0, 0.0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1.0, 1.0, 1.0,
    });
    const kv = try allocator.dupe(f64, &[_]f64{
        0.0, 0.0, 0.0, 0.5, 0.5, 1.0, 1.0, 1.0,
    });

    const s2 = std.math.sqrt1_2;
    const cx = [_]f64{ 1.0, 1.0, 0.0, -1.0, -1.0, -1.0, 0.0, 1.0, 1.0 };
    const cy = [_]f64{ 0.0, 1.0, 1.0, 1.0, 0.0, -1.0, -1.0, -1.0, 0.0 };
    const wu = [_]f64{ 1.0, s2, 1.0, s2, 1.0, s2, 1.0, s2, 1.0 };

    const cr = [_]f64{ 0.0, 1.0, 1.0, 1.0, 0.0 };
    const cz = [_]f64{ -1.0, -1.0, 0.0, 1.0, 1.0 };
    const wv = [_]f64{ 1.0, s2, 1.0, s2, 1.0 };

    const ctrl = try allocator.alloc(Vec4, nu * nv);
    for (0..nu) |i| {
        for (0..nv) |j| {
            const x = radius * cr[j] * cx[i];
            const y = radius * cr[j] * cy[i];
            const z = radius * cz[j];
            const w = wu[i] * wv[j];
            ctrl[i * nv + j] = makeH(x, y, z, w);
        }
    }

    return .{
        .p = p,
        .q = q,
        .nu = nu,
        .nv = nv,
        .knots_u = ku,
        .knots_v = kv,
        .ctrl = ctrl,
    };
}

/// Exact NURBS torus with major radius R and minor radius r (9x9 biquadratic).
pub fn buildTorus(allocator: std.mem.Allocator, big_r: f64, small_r: f64) !NurbsSurface {
    const nu: usize = 9;
    const nv: usize = 9;
    const p: usize = 2;
    const q: usize = 2;

    const ku = try allocator.dupe(f64, &[_]f64{
        0.0, 0.0, 0.0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1.0, 1.0, 1.0,
    });
    const kv = try allocator.dupe(f64, &[_]f64{
        0.0, 0.0, 0.0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1.0, 1.0, 1.0,
    });

    const s2 = std.math.sqrt1_2;
    const cx = [_]f64{ 1.0, 1.0, 0.0, -1.0, -1.0, -1.0, 0.0, 1.0, 1.0 };
    const cy = [_]f64{ 0.0, 1.0, 1.0, 1.0, 0.0, -1.0, -1.0, -1.0, 0.0 };
    const w9 = [_]f64{ 1.0, s2, 1.0, s2, 1.0, s2, 1.0, s2, 1.0 };

    const ctrl = try allocator.alloc(Vec4, nu * nv);
    for (0..nu) |i| {
        for (0..nv) |j| {
            const rad = big_r + small_r * cx[j];
            const x = rad * cx[i];
            const y = rad * cy[i];
            const z = small_r * cy[j];
            const w = w9[i] * w9[j];
            ctrl[i * nv + j] = makeH(x, y, z, w);
        }
    }

    return .{
        .p = p,
        .q = q,
        .nu = nu,
        .nv = nv,
        .knots_u = ku,
        .knots_v = kv,
        .ctrl = ctrl,
    };
}

/// Bicubic swept aerodynamic turbine blade surface with non-uniform clamped knots and varying weights.
pub fn buildTurbineBlade(allocator: std.mem.Allocator) !NurbsSurface {
    const nu: usize = 14;
    const nv: usize = 10;
    const p: usize = 3;
    const q: usize = 3;

    const ku = try allocator.alloc(f64, nu + p + 1);
    for (0..p + 1) |i| ku[i] = 0.0;
    const inner_u = nu - p - 1;
    for (0..inner_u) |k| {
        ku[p + 1 + k] = @as(f64, @floatFromInt(k + 1)) / @as(f64, @floatFromInt(inner_u + 1));
    }
    for (nu..nu + p + 1) |i| ku[i] = 1.0;

    const kv = try allocator.alloc(f64, nv + q + 1);
    for (0..q + 1) |i| kv[i] = 0.0;
    const inner_v = nv - q - 1;
    for (0..inner_v) |k| {
        kv[q + 1 + k] = @as(f64, @floatFromInt(k + 1)) / @as(f64, @floatFromInt(inner_v + 1));
    }
    for (nv..nv + q + 1) |i| kv[i] = 1.0;

    const ctrl = try allocator.alloc(Vec4, nu * nv);
    for (0..nu) |i| {
        const s = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(nu - 1));
        const span_z = 5.0 * s;
        const twist = 0.55 * s;
        const chord = 2.2 - 0.85 * s;
        const sweep = 0.6 * s * s;

        for (0..nv) |j| {
            const t = @as(f64, @floatFromInt(j)) / @as(f64, @floatFromInt(nv - 1));
            const theta = std.math.pi * t;
            const xc = chord * (0.5 - 0.5 * @cos(theta));
            const camber = 0.16 * chord * @sin(theta);
            const thick = 0.18 * chord * (0.2969 * @sqrt(@max(xc / chord, 0.0)) - 0.126 * (xc / chord));
            const yc = camber + thick * @sin(std.math.pi * (t - 0.5));

            const xr = xc * @cos(twist) - yc * @sin(twist) + sweep;
            const yr = xc * @sin(twist) + yc * @cos(twist);
            const w = 1.0 + 0.35 * @sin(std.math.pi * t) * (1.0 - 0.4 * s);
            ctrl[i * nv + j] = makeH(xr, yr, span_z, w);
        }
    }

    return .{
        .p = p,
        .q = q,
        .nu = nu,
        .nv = nv,
        .knots_u = ku,
        .knots_v = kv,
        .ctrl = ctrl,
    };
}

/// Biquartic / cubic freeform CAD saddle patch with an interior double knot in U.
pub fn buildFreeformSaddle(allocator: std.mem.Allocator) !NurbsSurface {
    const nu: usize = 12;
    const nv: usize = 12;
    const p: usize = 4;
    const q: usize = 3;

    const ku = try allocator.dupe(f64, &[_]f64{
        0.0, 0.0, 0.0, 0.0, 0.0,
        0.15, 0.30, 0.50, 0.50, 0.65, 0.80, 0.90,
        1.0, 1.0, 1.0, 1.0, 1.0,
    });
    const kv = try allocator.dupe(f64, &[_]f64{
        0.0, 0.0, 0.0, 0.0,
        0.12, 0.25, 0.38, 0.50, 0.62, 0.75, 0.88, 0.94,
        1.0, 1.0, 1.0, 1.0,
    });

    const ctrl = try allocator.alloc(Vec4, nu * nv);
    for (0..nu) |i| {
        const u = (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(nu - 1))) * 2.0 - 1.0;
        for (0..nv) |j| {
            const v = (@as(f64, @floatFromInt(j)) / @as(f64, @floatFromInt(nv - 1))) * 2.0 - 1.0;
            const x = 3.0 * u + 0.12 * @sin(2.5 * v);
            const y = 3.0 * v + 0.12 * @cos(2.5 * u);
            const z = 0.75 * (u * u - v * v) + 0.28 * @cos(2.0 * u) * @sin(2.0 * v);
            const w = 1.0 + 0.45 * @exp(-(u * u + v * v));
            ctrl[i * nv + j] = makeH(x, y, z, w);
        }
    }

    return .{
        .p = p,
        .q = q,
        .nu = nu,
        .nv = nv,
        .knots_u = ku,
        .knots_v = kv,
        .ctrl = ctrl,
    };
}
