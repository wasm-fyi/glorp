const std = @import("std");
const basis = @import("basis.zig");
const F32x4 = basis.F32x4;

pub const NX: usize = 24;
pub const NY: usize = 24;
pub const NZ: usize = 24;
pub const NCELLS: usize = NX * NY * NZ;

pub const NU: usize = (NX + 1) * NY * NZ;
pub const NV: usize = NX * (NY + 1) * NZ;
pub const NW: usize = NX * NY * (NZ + 1);

pub const DX: f32 = 1.0 / @as(f32, @floatFromInt(NX));
pub const INV_DX: f32 = @as(f32, @floatFromInt(NX));

pub const MAX_PARTICLES: usize = 8192;

pub const CELL_AIR: u8 = 0;
pub const CELL_LIQUID: u8 = 1;
pub const CELL_SOLID: u8 = 2;

/// Memory64 PolyPIC particle storing position + full 27-mode polynomial velocity representation
/// (3 components x 7 F32x4 SIMD vectors = 84 floats / 336 bytes per particle).
pub const PolyParticle = struct {
    x: f32,
    y: f32,
    z: f32,
    _pad: f32 = 0.0,
    cu: [7]F32x4, // 27 orthonormal polynomial modes for u
    cv: [7]F32x4, // 27 orthonormal polynomial modes for v
    cw: [7]F32x4, // 27 orthonormal polynomial modes for w
};

pub const MacGrid = struct {
    // Staggered MAC face velocities
    u: []f32,
    v: []f32,
    w: []f32,
    // P2G weight accumulators
    wu: []f32,
    wv: []f32,
    ww: []f32,
    // Cell classification, divergence, pressure, and PCG workspace
    cell_type: []u8,
    div: []f32,
    p: []f32,
    r: []f32,
    z: []f32,
    d: []f32,
    ad: []f32,
    diag_a: []f32,
    inv_diag: []f32,
    // Particle pool
    particles: []PolyParticle,
    particle_count: usize,

    pub fn init(alloc: std.mem.Allocator) !MacGrid {
        return MacGrid{
            .u = try alloc.alloc(f32, NU),
            .v = try alloc.alloc(f32, NV),
            .w = try alloc.alloc(f32, NW),
            .wu = try alloc.alloc(f32, NU),
            .wv = try alloc.alloc(f32, NV),
            .ww = try alloc.alloc(f32, NW),
            .cell_type = try alloc.alloc(u8, NCELLS),
            .div = try alloc.alloc(f32, NCELLS),
            .p = try alloc.alloc(f32, NCELLS),
            .r = try alloc.alloc(f32, NCELLS),
            .z = try alloc.alloc(f32, NCELLS),
            .d = try alloc.alloc(f32, NCELLS),
            .ad = try alloc.alloc(f32, NCELLS),
            .diag_a = try alloc.alloc(f32, NCELLS),
            .inv_diag = try alloc.alloc(f32, NCELLS),
            .particles = try alloc.alloc(PolyParticle, MAX_PARTICLES),
            .particle_count = 0,
        };
    }
};

pub inline fn cellIdx(ix: usize, iy: usize, iz: usize) usize {
    return (iz * NY + iy) * NX + ix;
}

pub inline fn uIdx(ix: usize, iy: usize, iz: usize) usize {
    return (iz * NY + iy) * (NX + 1) + ix;
}

pub inline fn vIdx(ix: usize, iy: usize, iz: usize) usize {
    return (iz * (NY + 1) + iy) * NX + ix;
}

pub inline fn wIdx(ix: usize, iy: usize, iz: usize) usize {
    return (iz * NY + iy) * NX + ix;
}

pub inline fn clampf(v: f32, lo: f32, hi: f32) f32 {
    return @min(@max(v, lo), hi);
}

/// Static domain solid walls + submerged central baffle obstacle.
pub inline fn isSolidCell(ix: usize, iy: usize, iz: usize) bool {
    if (ix == 0 or ix == NX - 1 or iy == 0 or iy == NY - 1 or iz == 0 or iz == NZ - 1) {
        return true;
    }
    // Submerged weir/baffle in lower-middle basin
    if (ix >= 11 and ix <= 12 and iy <= 7 and iz >= 6 and iz <= 17) {
        return true;
    }
    return false;
}
