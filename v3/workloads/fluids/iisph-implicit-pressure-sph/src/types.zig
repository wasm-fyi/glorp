const std = @import("std");

pub const MAX_FLUID: usize = 3072;
pub const MAX_BOUND: usize = 3072;
pub const MAX_FLUID_EDGES: usize = MAX_FLUID * 72;
pub const MAX_BOUND_EDGES: usize = MAX_FLUID * 40;

// Physical constants (SI units)
pub const DX: f32 = 0.04;
pub const H: f32 = 2.0 * DX; // Support radius = 0.08 m
pub const H2: f32 = H * H;
pub const INV_H: f32 = 1.0 / H;
pub const RHO0: f32 = 1000.0;
pub const PARTICLE_MASS: f32 = RHO0 * DX * DX * DX; // 0.064 kg
pub const GRAVITY_Y: f32 = -9.81;
pub const VISCOSITY: f32 = 0.015;
pub const BOUND_FRICTION: f32 = 0.008;
pub const COHESION: f32 = 0.02;
pub const OMEGA: f32 = 0.5;
pub const MAX_JACOBI_ITERS: usize = 20;
pub const MIN_JACOBI_ITERS: usize = 2;
pub const MAX_DENSITY_ERR: f32 = 0.001; // 0.1% compression tolerance

// Rigid tank interior dimensions
pub const DOM_MIN_X: f32 = 0.0;
pub const DOM_MIN_Y: f32 = 0.0;
pub const DOM_MIN_Z: f32 = 0.0;
pub const DOM_MAX_X: f32 = 1.12;
pub const DOM_MAX_Y: f32 = 0.96;
pub const DOM_MAX_Z: f32 = 0.64;

// Uniform spatial hash grid covering tank + boundary padding
pub const GRID_MIN_X: f32 = -0.16;
pub const GRID_MIN_Y: f32 = -0.16;
pub const GRID_MIN_Z: f32 = -0.16;
pub const GRID_NX: usize = 18;
pub const GRID_NY: usize = 16;
pub const GRID_NZ: usize = 12;
pub const GRID_CELLS: usize = GRID_NX * GRID_NY * GRID_NZ;

pub const Vec4f = @Vector(4, f32);

pub const SimState = struct {
    n_fluid: usize = 0,
    n_bound: usize = 0,

    // Fluid particle SoA state
    px: [MAX_FLUID]f32 = undefined,
    py: [MAX_FLUID]f32 = undefined,
    pz: [MAX_FLUID]f32 = undefined,
    vx: [MAX_FLUID]f32 = undefined,
    vy: [MAX_FLUID]f32 = undefined,
    vz: [MAX_FLUID]f32 = undefined,

    // Predicted advection velocities & non-pressure accelerations
    vx_adv: [MAX_FLUID]f32 = undefined,
    vy_adv: [MAX_FLUID]f32 = undefined,
    vz_adv: [MAX_FLUID]f32 = undefined,
    ax: [MAX_FLUID]f32 = undefined,
    ay: [MAX_FLUID]f32 = undefined,
    az: [MAX_FLUID]f32 = undefined,

    // IISPH density, diagonal, displacement, and pressure buffers
    rho: [MAX_FLUID]f32 = undefined,
    rho_adv: [MAX_FLUID]f32 = undefined,
    a_ii: [MAX_FLUID]f32 = undefined,
    p: [MAX_FLUID]f32 = undefined,
    p_next: [MAX_FLUID]f32 = undefined,
    d_ii_x: [MAX_FLUID]f32 = undefined,
    d_ii_y: [MAX_FLUID]f32 = undefined,
    d_ii_z: [MAX_FLUID]f32 = undefined,
    sum_dij_x: [MAX_FLUID]f32 = undefined,
    sum_dij_y: [MAX_FLUID]f32 = undefined,
    sum_dij_z: [MAX_FLUID]f32 = undefined,

    // Akinci static boundary particles & boundary volume psi_b
    bx: [MAX_BOUND]f32 = undefined,
    by: [MAX_BOUND]f32 = undefined,
    bz: [MAX_BOUND]f32 = undefined,
    b_psi: [MAX_BOUND]f32 = undefined,

    // Counting-sort uniform grids (fluid & boundary)
    f_cell_start: [GRID_CELLS + 1]u32 = undefined,
    f_cell_count: [GRID_CELLS]u32 = undefined,
    f_sorted_idx: [MAX_FLUID]u32 = undefined,
    f_part_cell: [MAX_FLUID]u32 = undefined,

    b_cell_start: [GRID_CELLS + 1]u32 = undefined,
    b_cell_count: [GRID_CELLS]u32 = undefined,
    b_sorted_idx: [MAX_BOUND]u32 = undefined,
    b_part_cell: [MAX_BOUND]u32 = undefined,

    // CSR memory64 particle neighbor graph (fluid -> fluid)
    fnbr_off: [MAX_FLUID + 1]u32 = undefined,
    fnbr_idx: [MAX_FLUID_EDGES]u32 = undefined,
    fnbr_wx: [MAX_FLUID_EDGES]f32 = undefined,
    fnbr_wy: [MAX_FLUID_EDGES]f32 = undefined,
    fnbr_wz: [MAX_FLUID_EDGES]f32 = undefined,
    fnbr_total: usize = 0,

    // CSR memory64 particle neighbor graph (fluid -> boundary)
    bnbr_off: [MAX_FLUID + 1]u32 = undefined,
    bnbr_idx: [MAX_BOUND_EDGES]u32 = undefined,
    bnbr_wx: [MAX_BOUND_EDGES]f32 = undefined,
    bnbr_wy: [MAX_BOUND_EDGES]f32 = undefined,
    bnbr_wz: [MAX_BOUND_EDGES]f32 = undefined,
    bnbr_total: usize = 0,

    // Scratch arrays for Morton Z-order reordering
    tmp_f: [MAX_FLUID]f32 = undefined,
    morton_pairs: [MAX_FLUID]MortonEntry = undefined,
};

pub const MortonEntry = struct {
    code: u32,
    idx: u32,
};

pub fn hashF32(h: *std.hash.Wyhash, v: f32) void {
    const bits: u32 = @bitCast(if (v == 0.0) @as(f32, 0.0) else v);
    h.update(std.mem.asBytes(&bits));
}

pub fn hashF64(h: *std.hash.Wyhash, v: f64) void {
    const bits: u64 = @bitCast(if (v == 0.0) @as(f64, 0.0) else v);
    h.update(std.mem.asBytes(&bits));
}
