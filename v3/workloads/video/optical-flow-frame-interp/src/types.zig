const std = @import("std");

pub const WIDTH: usize = 160;
pub const HEIGHT: usize = 120;
pub const PYR_LEVELS: usize = 4; // 160x120, 80x60, 40x30, 20x15

pub const FlowParams = struct {
    // Variational Horn-Schunck smoothness regularization weight (for normalized [0..1] luma)
    smooth_alpha: f32 = 0.045,
    // Successive Over-Relaxation (SOR) factor
    sor_omega: f32 = 1.55,
    // Charbonnier epsilon squared for robust L1-like data penalty (in [0..1] intensity units)
    charbonnier_eps2: f32 = 0.0004,
    // Softmax splatting Z-buffer sharpness beta
    splat_beta: f32 = 2.8,
    // Minimum splat coverage below which a pixel is classified as a disocclusion hole
    hole_thresh: f32 = 0.12,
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

    pub inline fn sampleBilinear(self: Plane, fx: f32, fy: f32) f32 {
        const cx = std.math.clamp(fx, 0.0, @as(f32, @floatFromInt(self.w - 1)));
        const cy = std.math.clamp(fy, 0.0, @as(f32, @floatFromInt(self.h - 1)));
        const x0: usize = @intFromFloat(@floor(cx));
        const y0: usize = @intFromFloat(@floor(cy));
        const x1 = @min(x0 + 1, self.w - 1);
        const y1 = @min(y0 + 1, self.h - 1);
        const wx = cx - @as(f32, @floatFromInt(x0));
        const wy = cy - @as(f32, @floatFromInt(y0));

        const p00 = self.get(x0, y0);
        const p10 = self.get(x1, y0);
        const p01 = self.get(x0, y1);
        const p11 = self.get(x1, y1);

        const top = @mulAdd(f32, wx, p10 - p00, p00);
        const bot = @mulAdd(f32, wx, p11 - p01, p01);
        return @mulAdd(f32, wy, bot - top, top);
    }

    pub inline fn row(self: Plane, y: usize) []f32 {
        return self.data[y * self.w .. (y + 1) * self.w];
    }

    pub inline fn rowConst(self: Plane, y: usize) []const f32 {
        return self.data[y * self.w .. (y + 1) * self.w];
    }
};

pub const FrameRgb = struct {
    r: Plane,
    g: Plane,
    b: Plane,

    pub fn alloc(allocator: std.mem.Allocator, w: usize, h: usize) !FrameRgb {
        return .{
            .r = try Plane.alloc(allocator, w, h),
            .g = try Plane.alloc(allocator, w, h),
            .b = try Plane.alloc(allocator, w, h),
        };
    }
};

pub const FlowField = struct {
    w: usize,
    h: usize,
    u: Plane,
    v: Plane,

    pub fn alloc(allocator: std.mem.Allocator, w: usize, h: usize) !FlowField {
        return .{
            .w = w,
            .h = h,
            .u = try Plane.alloc(allocator, w, h),
            .v = try Plane.alloc(allocator, w, h),
        };
    }

    pub fn zero(self: FlowField) void {
        @memset(self.u.data, 0.0);
        @memset(self.v.data, 0.0);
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

// Softmax-splatting occlusion Z-buffer for forward flow warping
pub const SplatBuffer = struct {
    r: Plane,
    g: Plane,
    b: Plane,
    fu: Plane,
    fv: Plane,
    w_sum: Plane,
    // Maximum Z-importance score seen at each target pixel (z-buffer foreground depth proxy)
    z_max: Plane,
    // Raw un-softmaxed coverage (number of bilinear footprints landing on pixel)
    cov: Plane,

    pub fn alloc(allocator: std.mem.Allocator, w: usize, h: usize) !SplatBuffer {
        return .{
            .r = try Plane.alloc(allocator, w, h),
            .g = try Plane.alloc(allocator, w, h),
            .b = try Plane.alloc(allocator, w, h),
            .fu = try Plane.alloc(allocator, w, h),
            .fv = try Plane.alloc(allocator, w, h),
            .w_sum = try Plane.alloc(allocator, w, h),
            .z_max = try Plane.alloc(allocator, w, h),
            .cov = try Plane.alloc(allocator, w, h),
        };
    }

    pub fn clear(self: SplatBuffer) void {
        @memset(self.r.data, 0.0);
        @memset(self.g.data, 0.0);
        @memset(self.b.data, 0.0);
        @memset(self.fu.data, 0.0);
        @memset(self.fv.data, 0.0);
        @memset(self.w_sum.data, 0.0);
        @memset(self.z_max.data, -1.0e9);
        @memset(self.cov.data, 0.0);
    }
};

pub const InterpWorkspace = struct {
    frame0: FrameRgb,
    frame1: FrameRgb,
    frame_gt_mid: FrameRgb,
    luma0: Plane,
    luma1: Plane,
    pyr0: GaussianPyramid,
    pyr1: GaussianPyramid,
    pyr_scratch: Plane,

    // Dense bidirectional optical flow fields F_{0->1} and F_{1->0}
    flow_01: FlowField,
    flow_10: FlowField,
    // Multi-scale flow pyramid scratch + variational solver scratch
    pyr_flows: [PYR_LEVELS]FlowField,
    du_buf: Plane,
    dv_buf: Plane,
    warped_buf: Plane,
    ix_buf: Plane,
    iy_buf: Plane,
    it_buf: Plane,
    med_u_buf: Plane,
    med_v_buf: Plane,

    // Forward-backward occlusion visibility masks [0..1] and softmax Z-metrics
    vis0: Plane,
    vis1: Plane,
    z_metric0: Plane,
    z_metric1: Plane,

    // Softmax splatting Z-buffers for forward & backward warping
    splat_fwd: SplatBuffer,
    splat_bwd: SplatBuffer,
    // Intermediate fused flow & hole/confidence masks for inpainting + refinement
    mid_flow: FlowField,
    hole_mask: []u8,
    conf_map: Plane,
    inpaint_tmp: FrameRgb,

    // 3 synthesized intermediate frames for 4x 30->120fps interpolation (t = 0.25, 0.50, 0.75)
    out_t25: FrameRgb,
    out_t50: FrameRgb,
    out_t75: FrameRgb,

    pub fn alloc(allocator: std.mem.Allocator) !InterpWorkspace {
        var pflows: [PYR_LEVELS]FlowField = undefined;
        var cw = WIDTH;
        var ch = HEIGHT;
        for (0..PYR_LEVELS) |l| {
            pflows[l] = try FlowField.alloc(allocator, cw, ch);
            cw = @max(1, cw / 2);
            ch = @max(1, ch / 2);
        }

        return .{
            .frame0 = try FrameRgb.alloc(allocator, WIDTH, HEIGHT),
            .frame1 = try FrameRgb.alloc(allocator, WIDTH, HEIGHT),
            .frame_gt_mid = try FrameRgb.alloc(allocator, WIDTH, HEIGHT),
            .luma0 = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .luma1 = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .pyr0 = try GaussianPyramid.alloc(allocator, WIDTH, HEIGHT),
            .pyr1 = try GaussianPyramid.alloc(allocator, WIDTH, HEIGHT),
            .pyr_scratch = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .flow_01 = try FlowField.alloc(allocator, WIDTH, HEIGHT),
            .flow_10 = try FlowField.alloc(allocator, WIDTH, HEIGHT),
            .pyr_flows = pflows,
            .du_buf = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .dv_buf = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .warped_buf = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .ix_buf = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .iy_buf = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .it_buf = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .med_u_buf = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .med_v_buf = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .vis0 = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .vis1 = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .z_metric0 = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .z_metric1 = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .splat_fwd = try SplatBuffer.alloc(allocator, WIDTH, HEIGHT),
            .splat_bwd = try SplatBuffer.alloc(allocator, WIDTH, HEIGHT),
            .mid_flow = try FlowField.alloc(allocator, WIDTH, HEIGHT),
            .hole_mask = try allocator.alloc(u8, WIDTH * HEIGHT),
            .conf_map = try Plane.alloc(allocator, WIDTH, HEIGHT),
            .inpaint_tmp = try FrameRgb.alloc(allocator, WIDTH, HEIGHT),
            .out_t25 = try FrameRgb.alloc(allocator, WIDTH, HEIGHT),
            .out_t50 = try FrameRgb.alloc(allocator, WIDTH, HEIGHT),
            .out_t75 = try FrameRgb.alloc(allocator, WIDTH, HEIGHT),
        };
    }
};

pub inline fn clampByte(v: f32) f32 {
    return std.math.clamp(v, 0.0, 255.0);
}
