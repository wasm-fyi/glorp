const std = @import("std");

pub const WIDTH: usize = 160;
pub const HEIGHT: usize = 120;
pub const CHROMA_W: usize = WIDTH / 2;
pub const CHROMA_H: usize = HEIGHT / 2;
pub const NUM_FRAMES: usize = 5;
pub const CENTER_IDX: usize = 2; // t-2, t-1, t0, t+1, t+2
pub const NUM_NEIGHBORS: usize = 4;

pub const PYR_LEVELS: usize = 3; // 160x120, 80x60, 40x30
pub const BLK_SIZE: usize = 8;
pub const GRID_W: usize = WIDTH / BLK_SIZE; // 20
pub const GRID_H: usize = HEIGHT / BLK_SIZE; // 15

pub const MctfParams = struct {
    // Base temporal bilateral bandwidth multiplier (relative to estimated noise sigma)
    temporal_h_luma: f32 = 1.65,
    temporal_h_chroma: f32 = 1.45,
    // Temporal decay for |dt| = 1 and |dt| = 2 frames
    dt1_weight: f32 = 0.92,
    dt2_weight: f32 = 0.72,
    // Robust per-pixel anti-ghosting threshold (multiples of sigma)
    ghost_sigma_k: f32 = 2.65,
    // Patch SSD consistency threshold multiplier for occlusion detection
    occ_ssd_k: f32 = 3.1,
    // Residual spatial bilateral strength on occluded pixels
    spatial_h_mul: f32 = 1.35,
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

    pub inline fn getClamped(self: Plane, x: isize, y: isize) f32 {
        const cx: usize = @intCast(std.math.clamp(x, 0, @as(isize, @intCast(self.w)) - 1));
        const cy: usize = @intCast(std.math.clamp(y, 0, @as(isize, @intCast(self.h)) - 1));
        return self.data[cy * self.w + cx];
    }

    pub inline fn row(self: Plane, y: usize) []f32 {
        return self.data[y * self.w .. (y + 1) * self.w];
    }

    pub inline fn rowConst(self: Plane, y: usize) []const f32 {
        return self.data[y * self.w .. (y + 1) * self.w];
    }
};

pub const FrameYuv = struct {
    y: Plane,
    u: Plane,
    v: Plane,

    pub fn alloc(allocator: std.mem.Allocator, w: usize, h: usize) !FrameYuv {
        return .{
            .y = try Plane.alloc(allocator, w, h),
            .u = try Plane.alloc(allocator, w / 2, h / 2),
            .v = try Plane.alloc(allocator, w / 2, h / 2),
        };
    }
};

pub const GaussianPyramid = struct {
    levels: [PYR_LEVELS]Plane,

    pub fn alloc(allocator: std.mem.Allocator, w: usize, h: usize) !GaussianPyramid {
        var levels: [PYR_LEVELS]Plane = undefined;
        var cw = w;
        var ch = h;
        for (0..PYR_LEVELS) |l| {
            levels[l] = try Plane.alloc(allocator, cw, ch);
            cw = @max(1, cw / 2);
            ch = @max(1, ch / 2);
        }
        return .{ .levels = levels };
    }
};

pub const MotionVector = struct {
    // Sub-pixel motion vector in quarter-pel units (dx = vx_qpel * 0.25)
    vx: f32 = 0.0,
    vy: f32 = 0.0,
    // Block matching MSE and reliability confidence in [0, 1]
    err_mse: f32 = 0.0,
    confidence: f32 = 1.0,
};

pub const MotionField = struct {
    gw: usize,
    gh: usize,
    mvs: []MotionVector,

    pub fn alloc(allocator: std.mem.Allocator, gw: usize, gh: usize) !MotionField {
        const buf = try allocator.alloc(MotionVector, gw * gh);
        @memset(buf, .{});
        return .{ .gw = gw, .gh = gh, .mvs = buf };
    }

    pub inline fn get(self: MotionField, bx: usize, by: usize) MotionVector {
        return self.mvs[by * self.gw + bx];
    }

    pub inline fn set(self: MotionField, bx: usize, by: usize, mv: MotionVector) void {
        self.mvs[by * self.gw + bx] = mv;
    }

    pub inline fn getClamped(self: MotionField, bx: isize, by: isize) MotionVector {
        const cx: usize = @intCast(std.math.clamp(bx, 0, @as(isize, @intCast(self.gw)) - 1));
        const cy: usize = @intCast(std.math.clamp(by, 0, @as(isize, @intCast(self.gh)) - 1));
        return self.mvs[cy * self.gw + cx];
    }
};

pub const MctfWorkspace = struct {
    clean_center: FrameYuv,
    noisy_frames: [NUM_FRAMES]FrameYuv,
    pyramids: [NUM_FRAMES]GaussianPyramid,
    pyr_scratch: Plane,
    // Neighbor indices: 0 -> frame 0 (t-2), 1 -> frame 1 (t-1), 2 -> frame 3 (t+1), 3 -> frame 4 (t+2)
    motion_fields: [NUM_NEIGHBORS]MotionField,
    coarse_mv_l2: MotionField,
    coarse_mv_l1: MotionField,
    mv_scratch: MotionField,
    warped_frames: [NUM_NEIGHBORS]FrameYuv,
    warped_conf: [NUM_NEIGHBORS]Plane,
    // Denoised temporal output & post-spatial-bilateral final output
    temporal_out: FrameYuv,
    final_out: FrameYuv,
    effective_samples: Plane,
    noise_samples: []f32,

    pub fn alloc(allocator: std.mem.Allocator) !MctfWorkspace {
        var noisy: [NUM_FRAMES]FrameYuv = undefined;
        var pyrs: [NUM_FRAMES]GaussianPyramid = undefined;
        for (0..NUM_FRAMES) |i| {
            noisy[i] = try FrameYuv.alloc(allocator, WIDTH, HEIGHT);
            pyrs[i] = try GaussianPyramid.alloc(allocator, WIDTH, HEIGHT);
        }

        var mfs: [NUM_NEIGHBORS]MotionField = undefined;
        var warped: [NUM_NEIGHBORS]FrameYuv = undefined;
        var wconf: [NUM_NEIGHBORS]Plane = undefined;
        for (0..NUM_NEIGHBORS) |i| {
            mfs[i] = try MotionField.alloc(allocator, GRID_W, GRID_H);
            warped[i] = try FrameYuv.alloc(allocator, WIDTH, HEIGHT);
            wconf[i] = try Plane.alloc(allocator, WIDTH, HEIGHT);
        }

        return .{
            .clean_center = try FrameYuv.alloc(allocator, WIDTH, HEIGHT),
            .noisy_frames = noisy,
            .pyramids = pyrs,
            .pyr_scratch = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .motion_fields = mfs,
            .coarse_mv_l2 = try MotionField.alloc(allocator, WIDTH / 32 + 1, HEIGHT / 32 + 1),
            .coarse_mv_l1 = try MotionField.alloc(allocator, WIDTH / 16, HEIGHT / 16),
            .mv_scratch = try MotionField.alloc(allocator, GRID_W, GRID_H),
            .warped_frames = warped,
            .warped_conf = wconf,
            .temporal_out = try FrameYuv.alloc(allocator, WIDTH, HEIGHT),
            .final_out = try FrameYuv.alloc(allocator, WIDTH, HEIGHT),
            .effective_samples = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .noise_samples = try allocator.alloc(f32, WIDTH * HEIGHT),
        };
    }
};

pub inline fn clampByte(v: f32) f32 {
    return std.math.clamp(v, 0.0, 255.0);
}
