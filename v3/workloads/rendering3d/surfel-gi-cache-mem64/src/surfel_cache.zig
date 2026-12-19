const std = @import("std");
const m = @import("math3d.zig");

const Vec3 = m.Vec3;

pub const MAX_SURFELS: usize = 6144;
pub const HASH_BUCKETS: usize = 16384;

pub const Surfel = struct {
    pos: Vec3,
    normal: Vec3,
    radius: f32,
    irradiance: Vec3,
    mean_short: Vec3,
    mean_long: Vec3,
    inconsistency: f32,
    age: u32,
    last_frame: u32,
    next_idx: i32,
};

pub const CacheStats = struct {
    surfels_spawned: u64,
    surfels_reused: u64,
    hash_probes: u64,
    gi_rays_traced: u64,
    gather_hits: u64,
};

pub const SurfelCache = struct {
    surfels: []Surfel,
    count: u32,
    buckets: []i32,
    base_cell: f32,

    pub fn init(alloc: std.mem.Allocator) !SurfelCache {
        const surfels = try alloc.alloc(Surfel, MAX_SURFELS);
        const buckets = try alloc.alloc(i32, HASH_BUCKETS);
        @memset(buckets, -1);
        return .{
            .surfels = surfels,
            .count = 0,
            .buckets = buckets,
            .base_cell = 0.24,
        };
    }

    pub inline fn cellSize(self: *const SurfelCache, cascade: u32) f32 {
        const shift: u5 = @intCast(@min(cascade, 5));
        return self.base_cell * @as(f32, @floatFromInt(@as(u32, 1) << shift));
    }

    pub inline fn cascadeForDist(self: *const SurfelCache, dist: f32) u32 {
        _ = self;
        if (dist < 2.2) return 0;
        if (dist < 4.5) return 1;
        return 2;
    }

    pub inline fn hashCoords(ix: i32, iy: i32, iz: i32, cascade: u32) usize {
        const ux: u32 = @bitCast(ix);
        const uy: u32 = @bitCast(iy);
        const uz: u32 = @bitCast(iz);
        const h = (ux *% 73856093) ^ (uy *% 19349663) ^ (uz *% 83492791) ^ (cascade *% 2654435761);
        return @as(usize, h & (HASH_BUCKETS - 1));
    }

    pub fn spawnSurfel(
        self: *SurfelCache,
        pos: Vec3,
        normal: Vec3,
        cam_dist: f32,
        frame: u32,
        stats: *CacheStats,
    ) bool {
        if (self.count >= MAX_SURFELS) return false;
        const casc = self.cascadeForDist(cam_dist);
        const cs = self.cellSize(casc);
        const ix: i32 = @intFromFloat(@floor(pos.x / cs));
        const iy: i32 = @intFromFloat(@floor(pos.y / cs));
        const iz: i32 = @intFromFloat(@floor(pos.z / cs));
        const b = hashCoords(ix, iy, iz, casc);

        const idx = self.count;
        self.count += 1;
        stats.surfels_spawned += 1;

        self.surfels[idx] = .{
            .pos = pos,
            .normal = normal,
            .radius = cs * 0.88,
            .irradiance = Vec3.zero(),
            .mean_short = Vec3.zero(),
            .mean_long = Vec3.zero(),
            .inconsistency = 1.0,
            .age = 0,
            .last_frame = frame,
            .next_idx = self.buckets[b],
        };
        self.buckets[b] = @intCast(idx);
        return true;
    }
};
