const std = @import("std");

pub const Vec4f = @Vector(4, f32);

pub const NUM_FRAMES: usize = 4;
pub const SRC_W: usize = 128;
pub const SRC_H: usize = 96;
pub const FOCAL_PX: f32 = 152.0;

pub const Rect = struct {
    x0: i32,
    y0: i32,
    w: usize,
    h: usize,
};

pub const ImageRGBF = struct {
    w: usize,
    h: usize,
    // Planar RGB float arrays for clean SIMD vectorization
    r: []f32,
    g: []f32,
    b: []f32,

    pub fn init(alloc: std.mem.Allocator, w: usize, h: usize) !ImageRGBF {
        const n = w * h;
        const r = try alloc.alloc(f32, n);
        const g = try alloc.alloc(f32, n);
        const b = try alloc.alloc(f32, n);
        @memset(r, 0.0);
        @memset(g, 0.0);
        @memset(b, 0.0);
        return .{ .w = w, .h = h, .r = r, .g = g, .b = b };
    }
};

pub const WarpedFrame = struct {
    id: usize,
    yaw_rad: f32,
    roi: Rect, // Bounding box on global cylindrical canvas
    img: ImageRGBF,
    valid: []u8, // 1 = valid warped pixel, 0 = outside source frame
    seam: []u8, // 1 = selected by GraphCut seam mask, 0 = excluded
    grad: []f32, // Sobel gradient magnitude for seam energy
};

pub const OverlapEdge = struct {
    a: usize,
    b: usize,
    overlap_pixels: usize,
    mean_a: f32,
    mean_b: f32,
    x0: i32,
    y0: i32,
    w: usize,
    h: usize,
};

pub const StitchStats = struct {
    pano_w: usize = 0,
    pano_h: usize = 0,
    overlap_edges: usize = 0,
    total_cut_energy: u64 = 0,
    total_flow_pushes: u64 = 0,
    gains: [NUM_FRAMES]f32 = .{ 1.0, 1.0, 1.0, 1.0 },
};

pub inline fn clampf(v: f32, lo: f32, hi: f32) f32 {
    return @min(hi, @max(lo, v));
}

pub inline fn clampi(v: i32, lo: i32, hi: i32) i32 {
    return @min(hi, @max(lo, v));
}

pub inline fn simdClamp01(v: Vec4f) Vec4f {
    const z: Vec4f = @splat(0.0);
    const o: Vec4f = @splat(1.0);
    return @min(o, @max(z, v));
}
