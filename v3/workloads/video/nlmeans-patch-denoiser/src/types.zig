const std = @import("std");

pub const WIDTH: usize = 160;
pub const HEIGHT: usize = 120;
pub const NUM_FRAMES: usize = 3; // t-1, t0, t+1
pub const CENTER_FRAME: usize = 1;

// 7x7 patch radius (P=3) over 11x11 spatial x 3 temporal search window (R=5)
pub const PATCH_RAD: usize = 3;
pub const PATCH_SIDE: usize = 2 * PATCH_RAD + 1; // 7
pub const PATCH_AREA: usize = PATCH_SIDE * PATCH_SIDE; // 49
pub const SEARCH_RAD: usize = 5;
pub const PAD: usize = SEARCH_RAD + PATCH_RAD + 1; // 9
pub const PAD_W: usize = WIDTH + 2 * PAD; // 178
pub const PAD_H: usize = HEIGHT + 2 * PAD; // 138

// Integral image covers the patch-padded support (WIDTH + 2*PATCH_RAD) x (HEIGHT + 2*PATCH_RAD)
pub const SUP_W: usize = WIDTH + 2 * PATCH_RAD; // 166
pub const SUP_H: usize = HEIGHT + 2 * PATCH_RAD; // 126
pub const SAT_W: usize = SUP_W + 1; // 167
pub const SAT_H: usize = SUP_H + 1; // 127

pub const LUT_SIZE: usize = 4096;

pub const NlmParams = struct {
    // Filtering bandwidth multiplier relative to estimated noise sigma
    h_factor: f32 = 1.08,
    // Noise variance subtraction bias factor (2 * sigma^2 * bias_factor)
    bias_factor: f32 = 0.85,
    // Temporal neighbor weight prior for |dt| = 1
    temporal_prior: f32 = 0.94,
    // Chroma weight contribution in joint luma+chroma patch distance (in Q2)
    chroma_dist_weight: f32 = 0.25,
    // Maximum LUT normalized excess MSE in multiples of h^2 (e^-12 < 6.2e-6)
    lut_max_x: f32 = 12.0,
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

pub const FrameYcc = struct {
    y: Plane,
    cb: Plane,
    cr: Plane,

    pub fn alloc(allocator: std.mem.Allocator, w: usize, h: usize) !FrameYcc {
        return .{
            .y = try Plane.alloc(allocator, w, h),
            .cb = try Plane.alloc(allocator, w, h),
            .cr = try Plane.alloc(allocator, w, h),
        };
    }
};

pub const PaddedQ4Frame = struct {
    y: []i32,
    cb: []i32,
    cr: []i32,

    pub fn alloc(allocator: std.mem.Allocator) !PaddedQ4Frame {
        const n = PAD_W * PAD_H;
        return .{
            .y = try allocator.alloc(i32, n),
            .cb = try allocator.alloc(i32, n),
            .cr = try allocator.alloc(i32, n),
        };
    }
};

pub const IntegralTable = struct {
    w: usize,
    h: usize,
    data: []u64,

    pub fn alloc(allocator: std.mem.Allocator) !IntegralTable {
        const buf = try allocator.alloc(u64, SAT_W * SAT_H);
        @memset(buf, 0);
        return .{ .w = SAT_W, .h = SAT_H, .data = buf };
    }
};

pub const DistanceLut = struct {
    table: []f32,
    max_x: f32,
    inv_step: f32,

    pub fn alloc(allocator: std.mem.Allocator) !DistanceLut {
        const buf = try allocator.alloc(f32, LUT_SIZE);
        return .{
            .table = buf,
            .max_x = 12.0,
            .inv_step = @as(f32, @floatFromInt(LUT_SIZE - 1)) / 12.0,
        };
    }

    pub inline fn lookup(self: DistanceLut, x: f32) f32 {
        if (x <= 0.0) return 1.0;
        if (x >= self.max_x) return 0.0;
        const pos = x * self.inv_step;
        const idx: usize = @intFromFloat(pos);
        const frac = pos - @as(f32, @floatFromInt(idx));
        const v0 = self.table[idx];
        const v1 = self.table[idx + 1];
        return @mulAdd(f32, frac, v1 - v0, v0);
    }
};

pub const NlmWorkspace = struct {
    clean_center: FrameYcc,
    noisy_frames: [NUM_FRAMES]FrameYcc,
    padded_frames: [NUM_FRAMES]FrameYcc,
    padded_q4: [NUM_FRAMES]PaddedQ4Frame,
    sat: IntegralTable,
    lut: DistanceLut,
    // Structure-tensor local texture bandwidth scale map in [0.75 .. 1.30]
    h_scale_map: Plane,
    // NLM weighted accumulators
    acc_y: Plane,
    acc_cb: Plane,
    acc_cr: Plane,
    acc_w: Plane,
    max_w: Plane,
    // Stage-1 NLM output & Stage-2 texture-preserving refined output
    stage1_out: FrameYcc,
    final_out: FrameYcc,
    // Scratch buffers for noise estimation and film grain generation
    scratch_a: []f32,
    scratch_b: []f32,

    pub fn alloc(allocator: std.mem.Allocator) !NlmWorkspace {
        var noisy: [NUM_FRAMES]FrameYcc = undefined;
        var padded: [NUM_FRAMES]FrameYcc = undefined;
        var q4: [NUM_FRAMES]PaddedQ4Frame = undefined;
        for (0..NUM_FRAMES) |i| {
            noisy[i] = try FrameYcc.alloc(allocator, WIDTH, HEIGHT);
            padded[i] = try FrameYcc.alloc(allocator, PAD_W, PAD_H);
            q4[i] = try PaddedQ4Frame.alloc(allocator);
        }

        return .{
            .clean_center = try FrameYcc.alloc(allocator, WIDTH, HEIGHT),
            .noisy_frames = noisy,
            .padded_frames = padded,
            .padded_q4 = q4,
            .sat = try IntegralTable.alloc(allocator),
            .lut = try DistanceLut.alloc(allocator),
            .h_scale_map = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .acc_y = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .acc_cb = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .acc_cr = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .acc_w = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .max_w = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .stage1_out = try FrameYcc.alloc(allocator, WIDTH, HEIGHT),
            .final_out = try FrameYcc.alloc(allocator, WIDTH, HEIGHT),
            .scratch_a = try allocator.alloc(f32, WIDTH * HEIGHT),
            .scratch_b = try allocator.alloc(f32, WIDTH * HEIGHT),
        };
    }
};

pub inline fn clampByte(v: f32) f32 {
    return std.math.clamp(v, 0.0, 255.0);
}
