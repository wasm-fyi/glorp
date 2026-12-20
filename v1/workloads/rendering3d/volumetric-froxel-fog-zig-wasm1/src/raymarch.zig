const std = @import("std");
const math3d = @import("math3d.zig");
const grid = @import("froxel_grid.zig");
const Vec4 = math3d.Vec4;

/// Temporally blend current froxel volume with reprojected previous-frame froxel history.
pub fn temporalReprojectAndBlend(
    ws: *grid.FroxelWorkspace,
    curr_cam: math3d.FrustumCamera,
    prev_cam: math3d.FrustumCamera,
    blend_alpha: f32,
) void {
    const inv_nx: f32 = 1.0 / @as(f32, @floatFromInt(grid.FROXEL_NX));
    const inv_ny: f32 = 1.0 / @as(f32, @floatFromInt(grid.FROXEL_NY));
    const nx_f: f32 = @floatFromInt(grid.FROXEL_NX);
    const ny_f: f32 = @floatFromInt(grid.FROXEL_NY);
    const nz_f: f32 = @floatFromInt(grid.FROXEL_NZ);
    const inv_tan_fov = 1.0 / prev_cam.tan_half_fov_y;
    const inv_aspect = 1.0 / prev_cam.aspect;
    const alpha_v: Vec4 = @splat(blend_alpha);
    const one_minus_alpha: Vec4 = @splat(1.0 - blend_alpha);

    for (0..grid.FROXEL_NZ) |z| {
        const depth = ws.slice_centers[z];
        const half_h = depth * curr_cam.tan_half_fov_y;
        const half_w = half_h * curr_cam.aspect;
        const slice_center = curr_cam.pos + curr_cam.forward * @as(Vec4, @splat(depth));

        for (0..grid.FROXEL_NY) |y| {
            const ndc_y = 1.0 - 2.0 * ((@as(f32, @floatFromInt(y)) + 0.5) * inv_ny);
            const row_base = slice_center + curr_cam.up * @as(Vec4, @splat(ndc_y * half_h));
            const row_idx = (z * grid.FROXEL_NY + y) * grid.FROXEL_NX;

            for (0..grid.FROXEL_NX) |x| {
                const ndc_x = 2.0 * ((@as(f32, @floatFromInt(x)) + 0.5) * inv_nx) - 1.0;
                const world_pos = row_base + curr_cam.right * @as(Vec4, @splat(ndc_x * half_w));
                const rel = world_pos - prev_cam.pos;

                const prev_z = math3d.dot3(rel, prev_cam.forward);
                if (prev_z <= prev_cam.near_z or prev_z >= prev_cam.far_z) continue;

                const prev_x = math3d.dot3(rel, prev_cam.right);
                const prev_y = math3d.dot3(rel, prev_cam.up);
                const u = 0.5 + 0.5 * (prev_x / (prev_z * inv_aspect * prev_cam.tan_half_fov_y));
                const v = 0.5 - 0.5 * ((prev_y * inv_tan_fov) / prev_z);
                if (u < 0.0 or u >= 1.0 or v < 0.0 or v >= 1.0) continue;

                const s_prev = math3d.depthToSlice(prev_z, nz_f, prev_cam.near_z, prev_cam.far_z);
                const px: usize = @min(grid.FROXEL_NX - 1, @as(usize, @intFromFloat(u * nx_f)));
                const py: usize = @min(grid.FROXEL_NY - 1, @as(usize, @intFromFloat(v * ny_f)));
                const pz: usize = @min(grid.FROXEL_NZ - 1, @as(usize, @intFromFloat(s_prev)));

                const curr_val = ws.curr[row_idx + x];
                const hist_val = ws.prev[grid.froxelIndex(px, py, pz)];
                ws.curr[row_idx + x] = curr_val * alpha_v + hist_val * one_minus_alpha;
            }
        }
    }
}

/// Front-to-back Beer-Lambert transmittance and scattered-radiance integration along all 160x90 rays.
pub fn integrateFroxelVolume(ws: *grid.FroxelWorkspace) void {
    const init_val: Vec4 = .{ 0.0, 0.0, 0.0, 1.0 };
    @memset(ws.accum[0..grid.FROXEL_SLICE_SIZE], init_val);

    // Slice 0 accumulation from initial (0, 0, 0, T=1)
    for (0..grid.FROXEL_NZ) |z| {
        const ds = ws.slice_thickness[z];
        const ds_vec: Vec4 = @splat(ds);
        const z_off = z * grid.FROXEL_SLICE_SIZE;

        for (0..grid.FROXEL_SLICE_SIZE) |xy| {
            const prev_acc = if (z == 0) init_val else ws.accum[(z - 1) * grid.FROXEL_SLICE_SIZE + xy];
            const frox = ws.curr[z_off + xy];

            const sigma_t = frox[3];
            const step_transmittance = @exp(-sigma_t * ds);
            const integ_factor = if (sigma_t > 1e-5)
                (1.0 - step_transmittance) / sigma_t
            else
                ds;

            const scatter_step = frox * @as(Vec4, @splat(integ_factor));
            const cur_T = prev_acc[3];
            const new_rgb = prev_acc + scatter_step * @as(Vec4, @splat(cur_T));
            const new_T = cur_T * step_transmittance;

            // Prevent unused warning on ds_vec while keeping w channel exact
            _ = ds_vec;
            ws.accum[z_off + xy] = .{ new_rgb[0], new_rgb[1], new_rgb[2], new_T };
        }
    }
}
