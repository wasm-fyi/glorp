const std = @import("std");

// 3D Ocean Flume MAC Grid organized into 4x4x4 active tiles
pub const TILE_DIM: usize = 4;
pub const TNX: usize = 10;
pub const TNY: usize = 6;
pub const TNZ: usize = 5;
pub const NTILES: usize = TNX * TNY * TNZ; // 300 tiles

pub const NX: usize = TNX * TILE_DIM; // 40
pub const NY: usize = TNY * TILE_DIM; // 24
pub const NZ: usize = TNZ * TILE_DIM; // 20
pub const NCELLS: usize = NX * NY * NZ; // 19,200 cells

pub const NU: usize = (NX + 1) * NY * NZ;
pub const NV: usize = NX * (NY + 1) * NZ;
pub const NW: usize = NX * NY * (NZ + 1);

pub const MAX_PARTICLES: usize = 20480;

// Physical parameters
pub const DX: f32 = 0.25; // 10.0m x 6.0m x 5.0m ocean basin
pub const INV_DX: f32 = 1.0 / DX;
pub const GRAVITY_Y: f32 = -9.81;
pub const FLIP_ALPHA: f32 = 0.95;

// Ferstl et al. (2016) narrow-band surface layer thicknesses (in world meters)
pub const BAND_INNER: f32 = 2.0 * DX; // Pure particle band [-2*dx, 0]
pub const BAND_OUTER: f32 = 3.2 * DX; // Blend + delete threshold [-3.2*dx, 0]
pub const PARTICLE_RADIUS: f32 = 0.62 * DX;
pub const TARGET_PARTS_PER_CELL: u8 = 4;

// Tile classification flags
pub const TILE_AIR: u8 = 0;
pub const TILE_SURFACE_BAND: u8 = 1;
pub const TILE_DEEP_GRID: u8 = 2;

pub inline fn cellIdx(i: usize, j: usize, k: usize) usize {
    return (k * NY + j) * NX + i;
}

pub inline fn uIdx(i: usize, j: usize, k: usize) usize {
    return (k * NY + j) * (NX + 1) + i;
}

pub inline fn vIdx(i: usize, j: usize, k: usize) usize {
    return (k * (NY + 1) + j) * NX + i;
}

pub inline fn wIdx(i: usize, j: usize, k: usize) usize {
    return (k * NY + j) * NX + i;
}

pub inline fn tileIdx(tx: usize, ty: usize, tz: usize) usize {
    return (tz * TNY + ty) * TNX + tx;
}

pub inline fn clampIdx(v: i32, limit: usize) usize {
    if (v <= 0) return 0;
    const lim: i32 = @intCast(limit - 1);
    if (v >= lim) return limit - 1;
    return @intCast(v);
}

pub const OceanSim = struct {
    // Active-tile sparse directory
    tile_kind: [NTILES]u8 = undefined,
    active_tiles: [NTILES]u16 = undefined,
    num_active_tiles: usize = 0,
    num_band_tiles: usize = 0,
    num_deep_tiles: usize = 0,

    // Staggered MAC face velocities (current, old for FLIP delta, pure-grid advected)
    u: [NU]f32 = undefined,
    v: [NV]f32 = undefined,
    w: [NW]f32 = undefined,
    u_old: [NU]f32 = undefined,
    v_old: [NV]f32 = undefined,
    w_old: [NW]f32 = undefined,
    u_grid: [NU]f32 = undefined,
    v_grid: [NV]f32 = undefined,
    w_grid: [NW]f32 = undefined,

    // P2G accumulation & extrapolation validity masks
    u_acc: [NU]f32 = undefined,
    u_wt: [NU]f32 = undefined,
    v_acc: [NV]f32 = undefined,
    v_wt: [NV]f32 = undefined,
    w_acc: [NW]f32 = undefined,
    w_wt: [NW]f32 = undefined,
    u_valid: [NU]u8 = undefined,
    v_valid: [NV]u8 = undefined,
    w_valid: [NW]u8 = undefined,
    u_valid_tmp: [NU]u8 = undefined,
    v_valid_tmp: [NV]u8 = undefined,
    w_valid_tmp: [NW]u8 = undefined,

    // Cell-centered level set, bathymetry solid mask, and Poisson PCG vectors
    phi: [NCELLS]f32 = undefined,
    phi_part: [NCELLS]f32 = undefined,
    phi_tmp: [NCELLS]f32 = undefined,
    solid: [NCELLS]u8 = undefined,
    part_count: [NCELLS]u8 = undefined,

    pressure: [NCELLS]f32 = undefined,
    rhs: [NCELLS]f32 = undefined,
    a_diag: [NCELLS]f32 = undefined,
    a_px: [NCELLS]f32 = undefined,
    a_py: [NCELLS]f32 = undefined,
    a_pz: [NCELLS]f32 = undefined,
    precond: [NCELLS]f32 = undefined,
    pcg_r: [NCELLS]f32 = undefined,
    pcg_z: [NCELLS]f32 = undefined,
    pcg_p: [NCELLS]f32 = undefined,
    pcg_ap: [NCELLS]f32 = undefined,

    // Narrow-band FLIP surface-layer particles (SoA)
    n_particles: usize = 0,
    px: [MAX_PARTICLES]f32 = undefined,
    py: [MAX_PARTICLES]f32 = undefined,
    pz: [MAX_PARTICLES]f32 = undefined,
    vx: [MAX_PARTICLES]f32 = undefined,
    vy: [MAX_PARTICLES]f32 = undefined,
    vz: [MAX_PARTICLES]f32 = undefined,

    // Deterministic PRNG state for Ferstl narrow-band particle reseeding (initialized in initBreakingOcean)
    rng_state: u64 = 0,

    // Cumulative narrow-band telemetry
    total_seeded: usize = 0,
    total_culled: usize = 0,
    total_pcg_iters: usize = 0,

    pub inline fn nextRand01(self: *OceanSim) f32 {
        var x = self.rng_state;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.rng_state = x;
        const r = x *% 0x2545F4914F6CDD1D;
        return @as(f32, @floatFromInt(r >> 40)) * (1.0 / 16777216.0);
    }

    pub fn addParticle(self: *OceanSim, x: f32, y: f32, z: f32, ux: f32, uy: f32, uz: f32) bool {
        if (self.n_particles >= MAX_PARTICLES) return false;
        const idx = self.n_particles;
        self.px[idx] = x;
        self.py[idx] = y;
        self.pz[idx] = z;
        self.vx[idx] = ux;
        self.vy[idx] = uy;
        self.vz[idx] = uz;
        self.n_particles += 1;
        return true;
    }

    /// Reclassifies every 4x4x4 tile into AIR, SURFACE_BAND, or DEEP_GRID from phi.
    pub fn rebuildActiveTiles(self: *OceanSim) void {
        self.num_active_tiles = 0;
        self.num_band_tiles = 0;
        self.num_deep_tiles = 0;

        var tz: usize = 0;
        while (tz < TNZ) : (tz += 1) {
            var ty: usize = 0;
            while (ty < TNY) : (ty += 1) {
                var tx: usize = 0;
                while (tx < TNX) : (tx += 1) {
                    var min_phi: f32 = 1.0e9;
                    var max_phi: f32 = -1.0e9;

                    var lz: usize = 0;
                    while (lz < TILE_DIM) : (lz += 1) {
                        const k = tz * TILE_DIM + lz;
                        var ly: usize = 0;
                        while (ly < TILE_DIM) : (ly += 1) {
                            const j = ty * TILE_DIM + ly;
                            var lx: usize = 0;
                            while (lx < TILE_DIM) : (lx += 1) {
                                const i = tx * TILE_DIM + lx;
                                const p = self.phi[cellIdx(i, j, k)];
                                if (p < min_phi) min_phi = p;
                                if (p > max_phi) max_phi = p;
                            }
                        }
                    }

                    const tid = tileIdx(tx, ty, tz);
                    if (min_phi > 2.5 * DX) {
                        self.tile_kind[tid] = TILE_AIR;
                    } else if (max_phi < -BAND_OUTER - DX) {
                        self.tile_kind[tid] = TILE_DEEP_GRID;
                        self.active_tiles[self.num_active_tiles] = @intCast(tid);
                        self.num_active_tiles += 1;
                        self.num_deep_tiles += 1;
                    } else {
                        self.tile_kind[tid] = TILE_SURFACE_BAND;
                        self.active_tiles[self.num_active_tiles] = @intCast(tid);
                        self.num_active_tiles += 1;
                        self.num_band_tiles += 1;
                    }
                }
            }
        }
    }
};

pub fn hashF32(h: *std.hash.Wyhash, v: f32) void {
    const bits: u32 = @bitCast(if (v == 0.0) @as(f32, 0.0) else v);
    h.update(std.mem.asBytes(&bits));
}

pub fn hashF64(h: *std.hash.Wyhash, v: f64) void {
    const bits: u64 = @bitCast(if (v == 0.0) @as(f64, 0.0) else v);
    h.update(std.mem.asBytes(&bits));
}
