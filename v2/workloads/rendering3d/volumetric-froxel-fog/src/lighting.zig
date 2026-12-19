const std = @import("std");
const math3d = @import("math3d.zig");
const noise = @import("noise.zig");
const grid = @import("froxel_grid.zig");
const Vec4 = math3d.Vec4;

pub const PointLight = struct {
    pos: Vec4,
    color: Vec4,
    radius: f32,
};

pub const SunLight = struct {
    dir_to_sun: Vec4,
    color: Vec4,
    orth_half: f32,
};

const Pillar = struct {
    x0: f32,
    x1: f32,
    z0: f32,
    z1: f32,
    height: f32,
};

const SCENE_PILLARS = [_]Pillar{
    .{ .x0 = -6.0, .x1 = -4.2, .z0 = 6.0, .z1 = 8.0, .height = 7.0 },
    .{ .x0 = -2.2, .x1 = -0.6, .z0 = 8.5, .z1 = 10.5, .height = 8.0 },
    .{ .x0 = 1.4, .x1 = 3.0, .z0 = 7.5, .z1 = 9.5, .height = 6.5 },
    .{ .x0 = 4.5, .x1 = 6.2, .z0 = 10.5, .z1 = 12.5, .height = 7.5 },
    .{ .x0 = -4.0, .x1 = 4.0, .z0 = 15.0, .z1 = 16.5, .height = 5.5 },
};

/// Build orthographic directional shadow heightfield for god-ray shaft occlusion.
pub fn buildSunShadowMap(ws: *grid.FroxelWorkspace, sun: SunLight) void {
    const res = grid.SHADOW_RES;
    const inv_res: f32 = 1.0 / @as(f32, @floatFromInt(res));
    const span = 2.0 * sun.orth_half;
    const inv_dy = 1.0 / @max(0.15, sun.dir_to_sun[1]);

    for (0..res) |sy| {
        const vz = ((@as(f32, @floatFromInt(sy)) + 0.5) * inv_res - 0.5) * span + 10.0;
        for (0..res) |sx| {
            const vx = ((@as(f32, @floatFromInt(sx)) + 0.5) * inv_res - 0.5) * span;
            var blocker_h: f32 = -10.0;

            for (SCENE_PILLARS) |p| {
                // Project pillar top along sun direction onto y=0 shadow plane
                const shift_x = sun.dir_to_sun[0] * inv_dy * p.height;
                const shift_z = sun.dir_to_sun[2] * inv_dy * p.height;
                const min_x = @min(p.x0, p.x0 - shift_x);
                const max_x = @max(p.x1, p.x1 - shift_x);
                const min_z = @min(p.z0, p.z0 - shift_z);
                const max_z = @max(p.z1, p.z1 - shift_z);
                if (vx >= min_x and vx <= max_x and vz >= min_z and vz <= max_z) {
                    if (p.height > blocker_h) blocker_h = p.height;
                }
            }
            ws.sun_shadow[sy * res + sx] = blocker_h;
        }
    }
}

inline fn sampleSunVisibility(ws: *const grid.FroxelWorkspace, pos: Vec4, sun: SunLight) f32 {
    const inv_dy = 1.0 / @max(0.15, sun.dir_to_sun[1]);
    // Trace sample down/up along sun ray to ground shadow plane y=0
    const proj_x = pos[0] - pos[1] * sun.dir_to_sun[0] * inv_dy;
    const proj_z = pos[2] - pos[1] * sun.dir_to_sun[2] * inv_dy;
    const span = 2.0 * sun.orth_half;
    const u = (proj_x / span) + 0.5;
    const v = ((proj_z - 10.0) / span) + 0.5;
    if (u < 0.0 or u >= 1.0 or v < 0.0 or v >= 1.0) return 1.0;

    const ix: usize = @min(grid.SHADOW_RES - 1, @as(usize, @intFromFloat(u * @as(f32, @floatFromInt(grid.SHADOW_RES)))));
    const iy: usize = @min(grid.SHADOW_RES - 1, @as(usize, @intFromFloat(v * @as(f32, @floatFromInt(grid.SHADOW_RES)))));
    const occluder_h = ws.sun_shadow[iy * grid.SHADOW_RES + ix];
    return if (pos[1] < occluder_h) 0.08 else 1.0;
}

/// Inject volumetric extinction + Henyey-Greenstein scattered radiance across all 160x90x64 froxels.
pub fn injectFroxelLighting(
    ws: *grid.FroxelWorkspace,
    cam: math3d.FrustumCamera,
    sun: SunLight,
    lights: []const PointLight,
    jitter: Vec4,
    time_offset: f32,
) void {
    const inv_nx: f32 = 1.0 / @as(f32, @floatFromInt(grid.FROXEL_NX));
    const inv_ny: f32 = 1.0 / @as(f32, @floatFromInt(grid.FROXEL_NY));
    const hg_g: f32 = 0.65;
    const ambient_vec: Vec4 = .{ 0.035, 0.048, 0.072, 0.0 };

    for (0..grid.FROXEL_NZ) |z| {
        const d0 = ws.slice_bounds[z];
        const d1 = ws.slice_bounds[z + 1];
        const depth = d0 + (d1 - d0) * (0.5 + jitter[2]);
        const half_h = depth * cam.tan_half_fov_y;
        const half_w = half_h * cam.aspect;
        const slice_center_pos = cam.pos + cam.forward * @as(Vec4, @splat(depth));

        for (0..grid.FROXEL_NY) |y| {
            const ndc_y = 1.0 - 2.0 * ((@as(f32, @floatFromInt(y)) + 0.5 + jitter[1]) * inv_ny);
            const row_base = slice_center_pos + cam.up * @as(Vec4, @splat(ndc_y * half_h));
            const row_idx = (z * grid.FROXEL_NY + y) * grid.FROXEL_NX;

            var x: usize = 0;
            while (x < grid.FROXEL_NX) : (x += 4) {
                // Evaluate 4 horizontally adjacent froxels in SIMD128 for view-dir & HG phase
                const xf = @as(f32, @floatFromInt(x)) + 0.5 + jitter[0];
                const ndc_x0 = 2.0 * (xf * inv_nx) - 1.0;
                const ndc_x1 = 2.0 * ((xf + 1.0) * inv_nx) - 1.0;
                const ndc_x2 = 2.0 * ((xf + 2.0) * inv_nx) - 1.0;
                const ndc_x3 = 2.0 * ((xf + 3.0) * inv_nx) - 1.0;

                const ndc_x4: Vec4 = .{ ndc_x0, ndc_x1, ndc_x2, ndc_x3 };
                const off_x4 = ndc_x4 * @as(Vec4, @splat(half_w));

                // Compute cos(theta) with sun across 4 lanes
                const p0 = row_base + cam.right * @as(Vec4, @splat(off_x4[0]));
                const p1 = row_base + cam.right * @as(Vec4, @splat(off_x4[1]));
                const p2 = row_base + cam.right * @as(Vec4, @splat(off_x4[2]));
                const p3 = row_base + cam.right * @as(Vec4, @splat(off_x4[3]));

                const v0 = math3d.normalize3(p0 - cam.pos);
                const v1 = math3d.normalize3(p1 - cam.pos);
                const v2 = math3d.normalize3(p2 - cam.pos);
                const v3 = math3d.normalize3(p3 - cam.pos);

                const cos_sun4: Vec4 = .{
                    math3d.dot3(v0, sun.dir_to_sun),
                    math3d.dot3(v1, sun.dir_to_sun),
                    math3d.dot3(v2, sun.dir_to_sun),
                    math3d.dot3(v3, sun.dir_to_sun),
                };
                const phase_sun4 = math3d.henyeyGreenstein4(cos_sun4, hg_g);

                const positions = [4]Vec4{ p0, p1, p2, p3 };
                const view_dirs = [4]Vec4{ v0, v1, v2, v3 };

                inline for (0..4) |lane| {
                    const pos = positions[lane];
                    const vdir = view_dirs[lane];
                    const med = noise.sampleFogMedium(pos, time_offset);
                    const vis = sampleSunVisibility(ws, pos, sun);
                    var in_scatter = ambient_vec + sun.color * @as(Vec4, @splat(vis * phase_sun4[lane]));

                    for (lights) |lt| {
                        const to_light = lt.pos - pos;
                        const dist_sq = math3d.dot3(to_light, to_light);
                        const r2 = lt.radius * lt.radius;
                        if (dist_sq < r2) {
                            const dist = @sqrt(@max(1e-4, dist_sq));
                            const ldir = to_light * @as(Vec4, @splat(1.0 / dist));
                            const atten_win = 1.0 - (dist_sq / r2);
                            const atten = (atten_win * atten_win) / (1.0 + dist_sq * 0.25);
                            const phase = math3d.henyeyGreenstein(math3d.dot3(vdir, ldir), 0.52);
                            in_scatter += lt.color * @as(Vec4, @splat(atten * phase));
                        }
                    }

                    const scatter_rgb = in_scatter * med.albedo * @as(Vec4, @splat(med.sigma_t));
                    ws.curr[row_idx + x + lane] = .{
                        scatter_rgb[0],
                        scatter_rgb[1],
                        scatter_rgb[2],
                        med.sigma_t,
                    };
                }
            }
        }
    }
}
