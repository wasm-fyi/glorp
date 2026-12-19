const std = @import("std");

pub const FULL_W: usize = 128;
pub const FULL_H: usize = 96;
pub const HALF_W: usize = 64;
pub const HALF_H: usize = 48;

// EEDI3 algorithmic parameters (matching tritical / VapourSynth eedi3 defaults)
pub const MDIS: usize = 20;
pub const TPITCH: usize = 2 * MDIS + 1; // 41 disparity states per pixel [-20..+20]
pub const NRAD: usize = 2; // 5-tap horizontal local patch [-2..+2]
pub const PAD: usize = MDIS * 3 + NRAD + 4; // Safe padding for 3*d cubic taps

pub const Eedi3Params = struct {
    alpha: f32 = 0.22,
    beta: f32 = 0.25,
    gamma: f32 = 36.0,
    vthresh0: f32 = 28.0,
    vthresh1: f32 = 56.0,
    vthresh2: f32 = 4.0,
};

pub const Plane = struct {
    w: usize,
    h: usize,
    data: []f32,

    pub fn alloc(allocator: std.mem.Allocator, w: usize, h: usize) !Plane {
        const buf = try allocator.alloc(f32, w * h);
        return .{ .w = w, .h = h, .data = buf };
    }

    pub inline fn get(self: Plane, x: usize, y: usize) f32 {
        return self.data[y * self.w + x];
    }

    pub inline fn set(self: Plane, x: usize, y: usize, v: f32) void {
        self.data[y * self.w + x] = v;
    }

    pub inline fn row(self: Plane, y: usize) []f32 {
        return self.data[y * self.w .. (y + 1) * self.w];
    }

    pub inline fn rowConst(self: Plane, y: usize) []const f32 {
        return self.data[y * self.w .. (y + 1) * self.w];
    }
};

// Memory64-backed scanline DP trellis workspace
pub const TrellisWorkspace = struct {
    max_w: usize,
    // Directional connection cost table: [x * TPITCH + d_idx]
    ccosts: []f32,
    // Forward Viterbi cumulative DP cost table: [x * TPITCH + d_idx]
    pcosts: []f32,
    // Backpointer delta table: [x * TPITCH + d_idx] in {-2, -1, 0, +1, +2}
    pbackt: []i8,
    // Optimal traced disparity path per scanline pixel in [-MDIS..+MDIS]
    fpath: []i16,
    // 4 padded reference scanlines (y-3, y-1, y+1, y+3)
    pad_r0: []f32,
    pad_r1: []f32,
    pad_r2: []f32,
    pad_r3: []f32,

    pub fn alloc(allocator: std.mem.Allocator, max_w: usize) !TrellisWorkspace {
        const trellis_len = max_w * TPITCH;
        const pad_len = max_w + 2 * PAD;
        return .{
            .max_w = max_w,
            .ccosts = try allocator.alloc(f32, trellis_len),
            .pcosts = try allocator.alloc(f32, trellis_len),
            .pbackt = try allocator.alloc(i8, trellis_len),
            .fpath = try allocator.alloc(i16, max_w),
            .pad_r0 = try allocator.alloc(f32, pad_len),
            .pad_r1 = try allocator.alloc(f32, pad_len),
            .pad_r2 = try allocator.alloc(f32, pad_len),
            .pad_r3 = try allocator.alloc(f32, pad_len),
        };
    }
};

pub inline fn clampPixel(v: f32) f32 {
    if (v < 0.0) return 0.0;
    if (v > 255.0) return 255.0;
    return v;
}
