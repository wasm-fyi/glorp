const std = @import("std");
const math3d = @import("math3d.zig");
const grid = @import("froxel_grid.zig");
const lighting = @import("lighting.zig");
const raymarch = @import("raymarch.zig");
const Vec4 = math3d.Vec4;

// Static 160x90x64 froxel workspace (~44 MB), explicitly reset every benchmark() invocation.
var g_ws: grid.FroxelWorkspace = undefined;

inline fn mix64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 1099511628211;
    x ^= x >> 33;
    return x;
}

fn verifyVolumetricInvariants() !void {
    // 1. Henyey-Greenstein isotropic (g=0) must equal 1/(4*pi) across all 4 SIMD lanes
    const cos4: Vec4 = .{ -0.8, -0.1, 0.3, 0.95 };
    const iso = math3d.henyeyGreenstein4(cos4, 0.0);
    const expected_iso: f32 = 1.0 / (4.0 * std.math.pi);
    inline for (0..4) |i| {
        if (@abs(iso[i] - expected_iso) > 1e-5) return error.HgIsotropicFailed;
    }

    // Forward scattering (g > 0) must strongly exceed backward scattering
    const fwd = math3d.henyeyGreenstein4(cos4, 0.65);
    if (fwd[3] <= fwd[0] * 10.0) return error.HgAnisotropyFailed;

    // 2. Beer-Lambert analytical transmittance check across all 64 exponential depth slices
    grid.clearWorkspace(&g_ws);
    grid.initDepthTables(&g_ws, 0.5, 64.0);
    const uniform_sigma: f32 = 0.08;
    const uniform_frox: Vec4 = .{ 0.04, 0.05, 0.06, uniform_sigma };
    @memset(&g_ws.curr, uniform_frox);
    raymarch.integrateFroxelVolume(&g_ws);

    const last_idx = (grid.FROXEL_NZ - 1) * grid.FROXEL_SLICE_SIZE;
    const final_T = g_ws.accum[last_idx][3];
    const analytical_T = @exp(-uniform_sigma * (64.0 - 0.5));
    if (@abs(final_T - analytical_T) > 1e-4) return error.BeerLambertMismatch;

    // Integrated radiance in uniform medium with constant source S and sigma_t satisfies L = (S/sigma_t)*(1 - T)
    const analytical_L_r = (0.04 / uniform_sigma) * (1.0 - analytical_T);
    if (@abs(g_ws.accum[last_idx][0] - analytical_L_r) > 1e-4) return error.ScatterIntegralMismatch;
}

export fn benchmark() u64 {
    verifyVolumetricInvariants() catch return 0xDEAD0001;

    grid.clearWorkspace(&g_ws);
    grid.initDepthTables(&g_ws, 0.5, 64.0);

    const lights = [_]lighting.PointLight{
        .{ .pos = .{ -3.2, 1.8, 9.0, 0.0 }, .color = .{ 2.8, 1.4, 0.6, 0.0 }, .radius = 8.5 },
        .{ .pos = .{ 3.4, 2.2, 11.5, 0.0 }, .color = .{ 0.8, 1.9, 3.2, 0.0 }, .radius = 9.0 },
        .{ .pos = .{ 0.2, 3.6, 17.5, 0.0 }, .color = .{ 2.2, 2.4, 1.8, 0.0 }, .radius = 10.0 },
    };

    const sun = lighting.SunLight{
        .dir_to_sun = math3d.normalize3(.{ 0.42, 0.68, 0.60, 0.0 }),
        .color = .{ 4.5, 3.9, 3.1, 0.0 },
        .orth_half = 16.0,
    };

    lighting.buildSunShadowMap(&g_ws, sun);

    const cam0 = math3d.makeCamera(
        .{ 0.0, 2.4, 0.0, 0.0 },
        .{ 0.2, 1.8, 14.0, 0.0 },
        0.5,
        64.0,
        1.05,
        16.0 / 9.0,
    );
    const cam1 = math3d.makeCamera(
        .{ 0.35, 2.48, 0.45, 0.0 },
        .{ 0.45, 1.85, 14.5, 0.0 },
        0.5,
        64.0,
        1.05,
        16.0 / 9.0,
    );

    // Frame 0: inject + integrate
    lighting.injectFroxelLighting(&g_ws, cam0, sun, &lights, .{ -0.18, 0.22, -0.15, 0.0 }, 0.0);
    @memcpy(&g_ws.prev, &g_ws.curr);

    // Frame 1: jittered camera + temporal reprojection + Beer-Lambert front-to-back integration
    lighting.injectFroxelLighting(&g_ws, cam1, sun, &lights, .{ 0.21, -0.19, 0.17, 0.0 }, 0.35);
    raymarch.temporalReprojectAndBlend(&g_ws, cam1, cam0, 0.35);
    raymarch.integrateFroxelVolume(&g_ws);

    // Hash far-slice integrated radiance & transmittance + mid-slice volumetric samples
    var digest: u64 = 14695981039346656037;
    const far_base = (grid.FROXEL_NZ - 1) * grid.FROXEL_SLICE_SIZE;
    const mid_base = (grid.FROXEL_NZ / 2) * grid.FROXEL_SLICE_SIZE;

    for (0..grid.FROXEL_SLICE_SIZE) |i| {
        if ((i & 3) == 0) {
            const vf = g_ws.accum[far_base + i];
            const vm = g_ws.accum[mid_base + i];
            const qr: u64 = @intFromFloat(std.math.clamp(vf[0] * 100000.0, 0.0, 1.0e9));
            const qg: u64 = @intFromFloat(std.math.clamp(vf[1] * 100000.0, 0.0, 1.0e9));
            const qb: u64 = @intFromFloat(std.math.clamp(vf[2] * 100000.0, 0.0, 1.0e9));
            const qt: u64 = @intFromFloat(std.math.clamp(vf[3] * 100000.0, 0.0, 1.0e9));
            const qmt: u64 = @intFromFloat(std.math.clamp(vm[3] * 100000.0, 0.0, 1.0e9));
            digest = mix64(digest, qr ^ (qg << 16) ^ (qb << 32) ^ (qt << 48) ^ qmt);
        }
    }

    return digest;
}
