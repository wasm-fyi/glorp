const std = @import("std");

pub const NX: usize = 32;
pub const NY: usize = 32;
pub const NZ: usize = 32;
pub const NCELLS: usize = NX * NY * NZ;
pub const DX: f32 = 1.0 / @as(f32, @floatFromInt(NX));
pub const INV_DX: f32 = @as(f32, @floatFromInt(NX));

pub const MAX_PARTICLES: usize = 32768;
pub const R_MIN: f32 = 0.10 * DX;
pub const R_MAX: f32 = 0.50 * DX;
pub const BAND_MIN: f32 = 0.10 * DX;
pub const BAND_MAX: f32 = 2.60 * DX;

pub const F32x4 = @Vector(4, f32);

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn add(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x + o.x, .y = self.y + o.y, .z = self.z + o.z };
    }
    pub inline fn sub(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x - o.x, .y = self.y - o.y, .z = self.z - o.z };
    }
    pub inline fn scale(self: Vec3, s: f32) Vec3 {
        return .{ .x = self.x * s, .y = self.y * s, .z = self.z * s };
    }
    pub inline fn len(self: Vec3) f32 {
        return @sqrt(self.x * self.x + self.y * self.y + self.z * self.z);
    }
};

pub const Particle = struct {
    x: f32,
    y: f32,
    z: f32,
    r: f32,
    sign: i8, // +1 exterior (positive seed), -1 interior (negative seed)
    escaped: u8,
    _pad: u16 = 0,
};

pub const PlsGrid = struct {
    phi: []f32,
    phi_stage1: []f32,
    phi_stage2: []f32,
    phi_rhs: []f32,
    phi_pos: []f32,
    phi_neg: []f32,
    phi_orig: []f32,
    u: []f32,
    v: []f32,
    w: []f32,
    cell_pos_cnt: []u16,
    cell_neg_cnt: []u16,
    particles: []Particle,
    particle_count: usize,

    pub fn init(alloc: std.mem.Allocator) !PlsGrid {
        return PlsGrid{
            .phi = try alloc.alloc(f32, NCELLS),
            .phi_stage1 = try alloc.alloc(f32, NCELLS),
            .phi_stage2 = try alloc.alloc(f32, NCELLS),
            .phi_rhs = try alloc.alloc(f32, NCELLS),
            .phi_pos = try alloc.alloc(f32, NCELLS),
            .phi_neg = try alloc.alloc(f32, NCELLS),
            .phi_orig = try alloc.alloc(f32, NCELLS),
            .u = try alloc.alloc(f32, NCELLS),
            .v = try alloc.alloc(f32, NCELLS),
            .w = try alloc.alloc(f32, NCELLS),
            .cell_pos_cnt = try alloc.alloc(u16, NCELLS),
            .cell_neg_cnt = try alloc.alloc(u16, NCELLS),
            .particles = try alloc.alloc(Particle, MAX_PARTICLES),
            .particle_count = 0,
        };
    }
};

pub inline fn idx3(ix: usize, iy: usize, iz: usize) usize {
    return (iz * NY + iy) * NX + ix;
}

pub inline fn clampIdx(i: isize, max_n: usize) usize {
    if (i <= 0) return 0;
    const u: usize = @intCast(i);
    if (u >= max_n) return max_n - 1;
    return u;
}

pub inline fn clampf(v: f32, lo: f32, hi: f32) f32 {
    return @min(@max(v, lo), hi);
}

pub const Rng = struct {
    state: u64,

    pub fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn nextF32(self: *Rng) f32 {
        const bits: u32 = @truncate(self.nextU64() >> 40);
        return @as(f32, @floatFromInt(bits)) * (1.0 / 16777216.0);
    }
};
