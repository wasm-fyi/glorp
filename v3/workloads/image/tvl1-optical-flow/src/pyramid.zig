const std = @import("std");

pub const Vec4f = @Vector(4, f32);

pub const PyramidLevel = struct {
    width: usize,
    height: usize,
    img0: []f32,
    img1: []f32,
};

pub const Pyramid = struct {
    levels: []PyramidLevel,

    pub fn build(
        allocator: std.mem.Allocator,
        src0: []const f32,
        src1: []const f32,
        width: usize,
        height: usize,
        num_scales: usize,
    ) !Pyramid {
        const levels = try allocator.alloc(PyramidLevel, num_scales);
        const tmp = try allocator.alloc(f32, width * height);
        defer allocator.free(tmp);

        // Level 0: lightly pre-smoothed copy of input images
        const n0 = width * height;
        const l0_i0 = try allocator.alloc(f32, n0);
        const l0_i1 = try allocator.alloc(f32, n0);
        gaussianBlur5(src0, l0_i0, tmp, width, height);
        gaussianBlur5(src1, l0_i1, tmp, width, height);
        levels[0] = .{ .width = width, .height = height, .img0 = l0_i0, .img1 = l0_i1 };

        var s: usize = 1;
        while (s < num_scales) : (s += 1) {
            const prev = levels[s - 1];
            const nw = @max(@as(usize, 8), prev.width / 2);
            const nh = @max(@as(usize, 8), prev.height / 2);
            const ni0 = try allocator.alloc(f32, nw * nh);
            const ni1 = try allocator.alloc(f32, nw * nh);

            // Smooth before 2x decimation to satisfy Nyquist anti-aliasing
            const sm0 = try allocator.alloc(f32, prev.width * prev.height);
            defer allocator.free(sm0);
            gaussianBlur5(prev.img0, sm0, tmp[0 .. prev.width * prev.height], prev.width, prev.height);
            downsample2x(sm0, prev.width, prev.height, ni0, nw, nh);

            gaussianBlur5(prev.img1, sm0, tmp[0 .. prev.width * prev.height], prev.width, prev.height);
            downsample2x(sm0, prev.width, prev.height, ni1, nw, nh);

            levels[s] = .{ .width = nw, .height = nh, .img0 = ni0, .img1 = ni1 };
        }

        return .{ .levels = levels };
    }
};

/// Separable 5-tap Gaussian binomial filter [1, 4, 6, 4, 1] / 16 with SIMD128 inner loops
/// and Neumann (clamped) boundary conditions.
pub fn gaussianBlur5(
    src: []const f32,
    dst: []f32,
    tmp: []f32,
    w: usize,
    h: usize,
) void {
    const k0: Vec4f = @splat(0.0625);
    const k1: Vec4f = @splat(0.25);
    const k2: Vec4f = @splat(0.375);

    // Horizontal pass: src -> tmp
    for (0..h) |y| {
        const row = y * w;
        // Left border (x = 0, 1)
        const s0 = src[row];
        const s1 = src[row + @min(1, w - 1)];
        const s2 = src[row + @min(2, w - 1)];
        const s3 = src[row + @min(3, w - 1)];
        tmp[row] = 0.0625 * s0 + 0.25 * s0 + 0.375 * s0 + 0.25 * s1 + 0.0625 * s2;
        if (w > 1) {
            tmp[row + 1] = 0.0625 * s0 + 0.25 * s0 + 0.375 * s1 + 0.25 * s2 + 0.0625 * s3;
        }

        var x: usize = 2;
        while (x + 4 <= w - 2) : (x += 4) {
            const vm2: Vec4f = src[row + x - 2 ..][0..4].*;
            const vm1: Vec4f = src[row + x - 1 ..][0..4].*;
            const v0: Vec4f = src[row + x ..][0..4].*;
            const vp1: Vec4f = src[row + x + 1 ..][0..4].*;
            const vp2: Vec4f = src[row + x + 2 ..][0..4].*;
            const acc = k0 * (vm2 + vp2) + k1 * (vm1 + vp1) + k2 * v0;
            tmp[row + x ..][0..4].* = acc;
        }
        while (x < w) : (x += 1) {
            const xm2 = if (x >= 2) x - 2 else 0;
            const xm1 = if (x >= 1) x - 1 else 0;
            const xp1 = @min(x + 1, w - 1);
            const xp2 = @min(x + 2, w - 1);
            tmp[row + x] = 0.0625 * (src[row + xm2] + src[row + xp2]) +
                0.25 * (src[row + xm1] + src[row + xp1]) +
                0.375 * src[row + x];
        }
    }

    // Vertical pass: tmp -> dst
    for (0..h) |y| {
        const ym2 = (if (y >= 2) y - 2 else 0) * w;
        const ym1 = (if (y >= 1) y - 1 else 0) * w;
        const y0 = y * w;
        const yp1 = @min(y + 1, h - 1) * w;
        const yp2 = @min(y + 2, h - 1) * w;

        var x: usize = 0;
        while (x + 4 <= w) : (x += 4) {
            const vm2: Vec4f = tmp[ym2 + x ..][0..4].*;
            const vm1: Vec4f = tmp[ym1 + x ..][0..4].*;
            const v0: Vec4f = tmp[y0 + x ..][0..4].*;
            const vp1: Vec4f = tmp[yp1 + x ..][0..4].*;
            const vp2: Vec4f = tmp[yp2 + x ..][0..4].*;
            dst[y0 + x ..][0..4].* = k0 * (vm2 + vp2) + k1 * (vm1 + vp1) + k2 * v0;
        }
        while (x < w) : (x += 1) {
            dst[y0 + x] = 0.0625 * (tmp[ym2 + x] + tmp[yp2 + x]) +
                0.25 * (tmp[ym1 + x] + tmp[yp1 + x]) +
                0.375 * tmp[y0 + x];
        }
    }
}

/// Area-averaging 2x2 downsample.
pub fn downsample2x(
    src: []const f32,
    sw: usize,
    sh: usize,
    dst: []f32,
    dw: usize,
    dh: usize,
) void {
    for (0..dh) |y| {
        const sy0 = @min(y * 2, sh - 1);
        const sy1 = @min(sy0 + 1, sh - 1);
        const r0 = sy0 * sw;
        const r1 = sy1 * sw;
        const dr = y * dw;
        for (0..dw) |x| {
            const sx0 = @min(x * 2, sw - 1);
            const sx1 = @min(sx0 + 1, sw - 1);
            dst[dr + x] = 0.25 * (src[r0 + sx0] + src[r0 + sx1] + src[r1 + sx0] + src[r1 + sx1]);
        }
    }
}

/// Centered finite-difference spatial gradients (Ix, Iy) with Neumann boundaries.
pub fn computeCenteredGradients(
    img: []const f32,
    gx: []f32,
    gy: []f32,
    w: usize,
    h: usize,
) void {
    const half: Vec4f = @splat(0.5);
    for (0..h) |y| {
        const ym = (if (y > 0) y - 1 else 0) * w;
        const y0 = y * w;
        const yp = @min(y + 1, h - 1) * w;

        // x = 0
        gx[y0] = 0.5 * (img[y0 + @min(1, w - 1)] - img[y0]);
        gy[y0] = 0.5 * (img[yp] - img[ym]);

        var x: usize = 1;
        while (x + 4 <= w - 1) : (x += 4) {
            const xm_v: Vec4f = img[y0 + x - 1 ..][0..4].*;
            const xp_v: Vec4f = img[y0 + x + 1 ..][0..4].*;
            const ym_v: Vec4f = img[ym + x ..][0..4].*;
            const yp_v: Vec4f = img[yp + x ..][0..4].*;
            gx[y0 + x ..][0..4].* = half * (xp_v - xm_v);
            gy[y0 + x ..][0..4].* = half * (yp_v - ym_v);
        }
        while (x < w) : (x += 1) {
            const xm = if (x > 0) x - 1 else 0;
            const xp = @min(x + 1, w - 1);
            gx[y0 + x] = 0.5 * (img[y0 + xp] - img[y0 + xm]);
            gy[y0 + x] = 0.5 * (img[yp + x] - img[ym + x]);
        }
    }
}

/// Bilinear interpolation with clamped Neumann borders.
inline fn sampleBilinear(img: []const f32, w: usize, h: usize, fx: f32, fy: f32) f32 {
    const max_x: f32 = @floatFromInt(w - 1);
    const max_y: f32 = @floatFromInt(h - 1);
    const cx = std.math.clamp(fx, 0.0, max_x);
    const cy = std.math.clamp(fy, 0.0, max_y);

    const x0: usize = @intFromFloat(@floor(cx));
    const y0: usize = @intFromFloat(@floor(cy));
    const x1: usize = @min(x0 + 1, w - 1);
    const y1: usize = @min(y0 + 1, h - 1);

    const ax = cx - @as(f32, @floatFromInt(x0));
    const ay = cy - @as(f32, @floatFromInt(y0));

    const r0 = y0 * w;
    const r1 = y1 * w;
    const v00 = img[r0 + x0];
    const v10 = img[r0 + x1];
    const v01 = img[r1 + x0];
    const v11 = img[r1 + x1];

    const top = v00 + ax * (v10 - v00);
    const bot = v01 + ax * (v11 - v01);
    return top + ay * (bot - top);
}

/// Warp target image I1 and its precomputed gradients (I1x, I1y) by current flow (u1, u2),
/// and precompute the linearization constant rho_c and squared gradient norm grad2.
pub fn warpAndLinearize(
    img0: []const f32,
    img1: []const f32,
    i1x_src: []const f32,
    i1y_src: []const f32,
    flow_x: []const f32,
    flow_y: []const f32,
    i1wx: []f32,
    i1wy: []f32,
    rho_c: []f32,
    grad2: []f32,
    w: usize,
    h: usize,
) void {
    for (0..h) |y| {
        const yf: f32 = @floatFromInt(y);
        const row = y * w;
        for (0..w) |x| {
            const idx = row + x;
            const xf: f32 = @floatFromInt(x);
            const wx = xf + flow_x[idx];
            const wy = yf + flow_y[idx];

            const iw = sampleBilinear(img1, w, h, wx, wy);
            const gx = sampleBilinear(i1x_src, w, h, wx, wy);
            const gy = sampleBilinear(i1y_src, w, h, wx, wy);

            i1wx[idx] = gx;
            i1wy[idx] = gy;
            rho_c[idx] = iw - gx * flow_x[idx] - gy * flow_y[idx] - img0[idx];
            grad2[idx] = gx * gx + gy * gy;
        }
    }
}

/// Bilinearly upsample a coarse flow field (u1_c, u2_c) onto a finer level and scale vectors
/// by the resolution ratio (dw / sw, dh / sh).
pub fn upsampleFlow(
    ux_src: []const f32,
    uy_src: []const f32,
    sw: usize,
    sh: usize,
    ux_dst: []f32,
    uy_dst: []f32,
    dw: usize,
    dh: usize,
) void {
    const scale_x = @as(f32, @floatFromInt(dw)) / @as(f32, @floatFromInt(sw));
    const scale_y = @as(f32, @floatFromInt(dh)) / @as(f32, @floatFromInt(sh));
    const inv_x = @as(f32, @floatFromInt(sw)) / @as(f32, @floatFromInt(dw));
    const inv_y = @as(f32, @floatFromInt(sh)) / @as(f32, @floatFromInt(dh));

    for (0..dh) |y| {
        const sy = (@as(f32, @floatFromInt(y)) + 0.5) * inv_y - 0.5;
        const row = y * dw;
        for (0..dw) |x| {
            const sx = (@as(f32, @floatFromInt(x)) + 0.5) * inv_x - 0.5;
            ux_dst[row + x] = sampleBilinear(ux_src, sw, sh, sx, sy) * scale_x;
            uy_dst[row + x] = sampleBilinear(uy_src, sw, sh, sx, sy) * scale_y;
        }
    }
}
