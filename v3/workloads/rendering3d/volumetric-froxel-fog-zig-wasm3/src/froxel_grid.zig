const math3d = @import("math3d.zig");
const Vec4 = math3d.Vec4;

pub const FROXEL_NX: usize = 160;
pub const FROXEL_NY: usize = 90;
pub const FROXEL_NZ: usize = 64;
pub const FROXEL_SLICE_SIZE: usize = FROXEL_NX * FROXEL_NY; // 14,400
pub const FROXEL_TOTAL: usize = FROXEL_NX * FROXEL_NY * FROXEL_NZ; // 921,600

pub const SHADOW_RES: usize = 64;

pub const FroxelWorkspace = struct {
    // [z][y][x] layout: xyz = scattered radiance, w = extinction coefficient sigma_t
    curr: [FROXEL_TOTAL]Vec4,
    prev: [FROXEL_TOTAL]Vec4,
    // Integrated front-to-back radiance (xyz) and remaining transmittance (w)
    accum: [FROXEL_TOTAL]Vec4,

    // Precomputed depth at slice boundaries [0..64] and centers [0..63]
    slice_bounds: [FROXEL_NZ + 1]f32,
    slice_centers: [FROXEL_NZ]f32,
    slice_thickness: [FROXEL_NZ]f32,

    // Directional sun shadow map for volumetric god-rays
    sun_shadow: [SHADOW_RES * SHADOW_RES]f32,
};

pub inline fn froxelIndex(x: usize, y: usize, z: usize) usize {
    return (z * FROXEL_NY + y) * FROXEL_NX + x;
}

pub fn initDepthTables(ws: *FroxelWorkspace, near_z: f32, far_z: f32) void {
    const nz_f: f32 = @floatFromInt(FROXEL_NZ);
    for (0..FROXEL_NZ + 1) |k| {
        ws.slice_bounds[k] = math3d.sliceToDepth(@floatFromInt(k), nz_f, near_z, far_z);
    }
    for (0..FROXEL_NZ) |k| {
        const d0 = ws.slice_bounds[k];
        const d1 = ws.slice_bounds[k + 1];
        ws.slice_centers[k] = 0.5 * (d0 + d1);
        ws.slice_thickness[k] = d1 - d0;
    }
}

pub fn clearWorkspace(ws: *FroxelWorkspace) void {
    const zero: Vec4 = .{ 0.0, 0.0, 0.0, 0.0 };
    @memset(&ws.curr, zero);
    @memset(&ws.prev, zero);
    @memset(&ws.accum, zero);
    @memset(&ws.sun_shadow, 100.0);
}
