const std = @import("std");
const types = @import("types.zig");
const Vec3 = types.Vec3;
const PlsGrid = types.PlsGrid;
const F32x4 = types.F32x4;

/// Classic Enright-Fedkiw (2002) 3D incompressible deformation vortex field:
///   u =  2 * sin^2(pi*x) * sin(2*pi*y) * sin(2*pi*z) * cos(pi*t / T)
///   v = -sin(2*pi*x) * sin^2(pi*y) * sin(2*pi*z) * cos(pi*t / T)
///   w = -sin(2*pi*x) * sin(2*pi*y) * sin^2(pi*z) * cos(pi*t / T)
/// Combined with a gentle secondary rotational shear to form razor-thin sheets.
pub fn evalEnrightVelocity(x: f32, y: f32, z: f32, t: f32, period: f32) Vec3 {
    const pi: f32 = std.math.pi;
    const phase = @cos(pi * t / period);

    const sx = @sin(pi * x);
    const sy = @sin(pi * y);
    const sz = @sin(pi * z);

    const s2x = @sin(2.0 * pi * x);
    const s2y = @sin(2.0 * pi * y);
    const s2z = @sin(2.0 * pi * z);

    const u = 2.0 * (sx * sx) * s2y * s2z * phase;
    const v = -s2x * (sy * sy) * s2z * phase;
    const w = -s2x * s2y * (sz * sz) * phase;

    return .{ .x = u, .y = v, .z = w };
}

/// Populate the 3D velocity grid at time `t` using SIMD-vectorized inner x-slices.
pub fn fillVelocityField(grid: *PlsGrid, t: f32, period: f32) void {
    const pi: f32 = std.math.pi;
    const phase: f32 = @cos(pi * t / period);

    for (0..types.NZ) |iz| {
        const z = (@as(f32, @floatFromInt(iz)) + 0.5) * types.DX;
        const sz = @sin(pi * z);
        const s2z = @sin(2.0 * pi * z);
        const sz2 = sz * sz;

        for (0..types.NY) |iy| {
            const y = (@as(f32, @floatFromInt(iy)) + 0.5) * types.DX;
            const sy = @sin(pi * y);
            const s2y = @sin(2.0 * pi * y);
            const sy2 = sy * sy;

            const base = types.idx3(0, iy, iz);
            const c_u: F32x4 = @splat(2.0 * s2y * s2z * phase);
            const c_v: F32x4 = @splat(-sy2 * s2z * phase);
            const c_w: F32x4 = @splat(-s2y * sz2 * phase);

            var ix: usize = 0;
            while (ix + 4 <= types.NX) : (ix += 4) {
                var sx_v: F32x4 = undefined;
                var s2x_v: F32x4 = undefined;
                inline for (0..4) |k| {
                    const x = (@as(f32, @floatFromInt(ix + k)) + 0.5) * types.DX;
                    sx_v[k] = @sin(pi * x);
                    s2x_v[k] = @sin(2.0 * pi * x);
                }
                const sx2_v = sx_v * sx_v;
                const u_v = sx2_v * c_u;
                const v_v = s2x_v * c_v;
                const w_v = s2x_v * c_w;

                const off = base + ix;
                inline for (0..4) |k| {
                    grid.u[off + k] = u_v[k];
                    grid.v[off + k] = v_v[k];
                    grid.w[off + k] = w_v[k];
                }
            }
        }
    }
}

/// Trilinear interpolation of a scalar field on the Memory64 grid.
pub fn sampleScalar(field: []const f32, x: f32, y: f32, z: f32) f32 {
    const gx = types.clampf(x * types.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(types.NX - 1)) - 1e-4);
    const gy = types.clampf(y * types.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(types.NY - 1)) - 1e-4);
    const gz = types.clampf(z * types.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(types.NZ - 1)) - 1e-4);

    const ix0: usize = @intFromFloat(@floor(gx));
    const iy0: usize = @intFromFloat(@floor(gy));
    const iz0: usize = @intFromFloat(@floor(gz));
    const ix1 = @min(ix0 + 1, types.NX - 1);
    const iy1 = @min(iy0 + 1, types.NY - 1);
    const iz1 = @min(iz0 + 1, types.NZ - 1);

    const tx = gx - @as(f32, @floatFromInt(ix0));
    const ty = gy - @as(f32, @floatFromInt(iy0));
    const tz = gz - @as(f32, @floatFromInt(iz0));

    // Pack the 4 corner pairs along x into SIMD lanes for fast trilinear blend
    const c00 = F32x4{
        field[types.idx3(ix0, iy0, iz0)],
        field[types.idx3(ix0, iy1, iz0)],
        field[types.idx3(ix0, iy0, iz1)],
        field[types.idx3(ix0, iy1, iz1)],
    };
    const c10 = F32x4{
        field[types.idx3(ix1, iy0, iz0)],
        field[types.idx3(ix1, iy1, iz0)],
        field[types.idx3(ix1, iy0, iz1)],
        field[types.idx3(ix1, iy1, iz1)],
    };
    const vtx: F32x4 = @splat(tx);
    const cx = @mulAdd(F32x4, c10 - c00, vtx, c00);

    const cy0 = @mulAdd(f32, cx[1] - cx[0], ty, cx[0]);
    const cy1 = @mulAdd(f32, cx[3] - cx[2], ty, cx[2]);
    return @mulAdd(f32, cy1 - cy0, tz, cy0);
}

/// Sample signed distance phi and normalized gradient grad(phi) at arbitrary point (x, y, z).
pub fn samplePhiAndNormal(phi: []const f32, x: f32, y: f32, z: f32) struct { val: f32, normal: Vec3 } {
    const val = sampleScalar(phi, x, y, z);
    const eps = 0.5 * types.DX;
    const inv2e = 1.0 / (2.0 * eps);
    const gx = (sampleScalar(phi, x + eps, y, z) - sampleScalar(phi, x - eps, y, z)) * inv2e;
    const gy = (sampleScalar(phi, x, y + eps, z) - sampleScalar(phi, x, y - eps, z)) * inv2e;
    const gz = (sampleScalar(phi, x, y, z + eps) - sampleScalar(phi, x, y, z - eps)) * inv2e;
    const mag = @sqrt(gx * gx + gy * gy + gz * gz + 1e-12);
    return .{
        .val = val,
        .normal = .{ .x = gx / mag, .y = gy / mag, .z = gz / mag },
    };
}
