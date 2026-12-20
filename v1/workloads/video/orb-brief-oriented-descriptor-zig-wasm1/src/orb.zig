const std = @import("std");
const lut = @import("brief_lut.zig");

pub const W0: usize = 128;
pub const H0: usize = 96;
pub const LEVELS: usize = 3;
pub const MAX_FEATURES: usize = 128;

pub const Keypoint = struct {
    x: i16,
    y: i16,
    level: u8,
    angle_bin: u8,
    response: f32,
    desc: [4]u64,
};

pub const Pyramid = struct {
    // Levels: 128x96 (12288), 64x48 (3072), 32x24 (768)
    l0: [W0 * H0]u8 align(16),
    l1: [(W0 / 2) * (H0 / 2)]u8 align(16),
    l2: [(W0 / 4) * (H0 / 4)]u8 align(16),
    s0: [W0 * H0]u8 align(16),
    s1: [(W0 / 2) * (H0 / 2)]u8 align(16),
    s2: [(W0 / 4) * (H0 / 4)]u8 align(16),
    scratch: [W0 * H0]u16 align(16),

    pub fn levelSlice(self: *Pyramid, lvl: usize) []u8 {
        return switch (lvl) {
            0 => &self.l0,
            1 => &self.l1,
            else => &self.l2,
        };
    }

    pub fn smoothSlice(self: *Pyramid, lvl: usize) []u8 {
        return switch (lvl) {
            0 => &self.s0,
            1 => &self.s1,
            else => &self.s2,
        };
    }

    pub fn levelDims(lvl: usize) struct { w: usize, h: usize } {
        return .{
            .w = W0 >> @intCast(lvl),
            .h = H0 >> @intCast(lvl),
        };
    }
};

inline fn clampIdx(v: i32, max_v: usize) usize {
    if (v < 0) return 0;
    const uv: usize = @intCast(v);
    return if (uv >= max_v) max_v - 1 else uv;
}

/// 5-tap separable Gaussian blur [1, 4, 6, 4, 1]/16 using @Vector(8, i16) SIMD.
pub fn gaussianBlur5x5(src: []const u8, dst: []u8, scratch: []u16, w: usize, h: usize) void {
    const k4: @Vector(8, u16) = @splat(4);
    const k6: @Vector(8, u16) = @splat(6);

    for (0..h) |y| {
        const row = y * w;
        var x: usize = 0;
        while (x < 2 and x < w) : (x += 1) {
            const xm2 = src[row + clampIdx(@as(i32, @intCast(x)) - 2, w)];
            const xm1 = src[row + clampIdx(@as(i32, @intCast(x)) - 1, w)];
            const x0 = src[row + x];
            const xp1 = src[row + clampIdx(@as(i32, @intCast(x)) + 1, w)];
            const xp2 = src[row + clampIdx(@as(i32, @intCast(x)) + 2, w)];
            scratch[row + x] = (@as(u16, xm2) + @as(u16, xp2) + 4 * (@as(u16, xm1) + @as(u16, xp1)) + 6 * @as(u16, x0)) >> 4;
        }
        while (x + 10 <= w) : (x += 8) {
            const vm2: @Vector(8, u16) = @as(@Vector(8, u8), src[row + x - 2 ..][0..8].*);
            const vm1: @Vector(8, u16) = @as(@Vector(8, u8), src[row + x - 1 ..][0..8].*);
            const v0: @Vector(8, u16) = @as(@Vector(8, u8), src[row + x ..][0..8].*);
            const vp1: @Vector(8, u16) = @as(@Vector(8, u8), src[row + x + 1 ..][0..8].*);
            const vp2: @Vector(8, u16) = @as(@Vector(8, u8), src[row + x + 2 ..][0..8].*);
            const sum = (vm2 + vp2) + k4 * (vm1 + vp1) + k6 * v0;
            const shifted = sum >> @as(@Vector(8, u4), @splat(4));
            scratch[row + x ..][0..8].* = shifted;
        }
        while (x < w) : (x += 1) {
            const xm2 = src[row + clampIdx(@as(i32, @intCast(x)) - 2, w)];
            const xm1 = src[row + clampIdx(@as(i32, @intCast(x)) - 1, w)];
            const x0 = src[row + x];
            const xp1 = src[row + clampIdx(@as(i32, @intCast(x)) + 1, w)];
            const xp2 = src[row + clampIdx(@as(i32, @intCast(x)) + 2, w)];
            scratch[row + x] = (@as(u16, xm2) + @as(u16, xp2) + 4 * (@as(u16, xm1) + @as(u16, xp1)) + 6 * @as(u16, x0)) >> 4;
        }
    }

    for (0..h) |y| {
        const iy: i32 = @intCast(y);
        const r_m2 = clampIdx(iy - 2, h) * w;
        const r_m1 = clampIdx(iy - 1, h) * w;
        const r_0 = y * w;
        const r_p1 = clampIdx(iy + 1, h) * w;
        const r_p2 = clampIdx(iy + 2, h) * w;

        var x: usize = 0;
        while (x + 8 <= w) : (x += 8) {
            const vm2: @Vector(8, u16) = scratch[r_m2 + x ..][0..8].*;
            const vm1: @Vector(8, u16) = scratch[r_m1 + x ..][0..8].*;
            const v0: @Vector(8, u16) = scratch[r_0 + x ..][0..8].*;
            const vp1: @Vector(8, u16) = scratch[r_p1 + x ..][0..8].*;
            const vp2: @Vector(8, u16) = scratch[r_p2 + x ..][0..8].*;
            const sum = (vm2 + vp2) + k4 * (vm1 + vp1) + k6 * v0;
            const out_v: @Vector(8, u8) = @truncate(sum >> @as(@Vector(8, u4), @splat(4)));
            dst[r_0 + x ..][0..8].* = out_v;
        }
        while (x < w) : (x += 1) {
            const sum = scratch[r_m2 + x] + scratch[r_p2 + x] + 4 * (scratch[r_m1 + x] + scratch[r_p1 + x]) + 6 * scratch[r_0 + x];
            dst[r_0 + x] = @intCast(sum >> 4);
        }
    }
}

fn downsample2x(src_smooth: []const u8, dst: []u8, src_w: usize, dst_w: usize, dst_h: usize) void {
    for (0..dst_h) |dy| {
        const sy = dy * 2;
        for (0..dst_w) |dx| {
            dst[dy * dst_w + dx] = src_smooth[sy * src_w + dx * 2];
        }
    }
}

pub fn buildPyramid(pyr: *Pyramid) void {
    gaussianBlur5x5(&pyr.l0, &pyr.s0, &pyr.scratch, W0, H0);
    downsample2x(&pyr.s0, &pyr.l1, W0, W0 / 2, H0 / 2);

    gaussianBlur5x5(&pyr.l1, &pyr.s1, &pyr.scratch, W0 / 2, H0 / 2);
    downsample2x(&pyr.s1, &pyr.l2, W0 / 2, W0 / 4, H0 / 4);

    gaussianBlur5x5(&pyr.l2, &pyr.s2, &pyr.scratch, W0 / 4, H0 / 4);
}

const CIRCLE16 = [16][2]i32{
    .{ 0, -3 },  .{ 1, -3 },  .{ 2, -2 },  .{ 3, -1 },
    .{ 3, 0 },   .{ 3, 1 },   .{ 2, 2 },   .{ 1, 3 },
    .{ 0, 3 },   .{ -1, 3 },  .{ -2, 2 },  .{ -3, 1 },
    .{ -3, 0 },  .{ -3, -1 }, .{ -2, -2 }, .{ -1, -3 },
};

fn isFast9Corner(img: []const u8, w: usize, x: usize, y: usize, thresh: i32) bool {
    const center: i32 = img[y * w + x];
    const hi = center + thresh;
    const lo = center - thresh;

    // Quick cardinal test on indices 0, 4, 8, 12
    var b_card: u32 = 0;
    var d_card: u32 = 0;
    inline for ([4]usize{ 0, 4, 8, 12 }) |idx| {
        const sx: usize = @intCast(@as(i32, @intCast(x)) + CIRCLE16[idx][0]);
        const sy: usize = @intCast(@as(i32, @intCast(y)) + CIRCLE16[idx][1]);
        const p: i32 = img[sy * w + sx];
        if (p > hi) b_card += 1;
        if (p < lo) d_card += 1;
    }
    if (b_card < 3 and d_card < 3) return false;

    var ring: [16]i32 = undefined;
    for (0..16) |k| {
        const sx: usize = @intCast(@as(i32, @intCast(x)) + CIRCLE16[k][0]);
        const sy: usize = @intCast(@as(i32, @intCast(y)) + CIRCLE16[k][1]);
        ring[k] = img[sy * w + sx];
    }

    // Check 9 contiguous brighter or darker samples around the 16-pixel ring
    var run_b: u32 = 0;
    var run_d: u32 = 0;
    for (0..32) |step| {
        const p = ring[step & 15];
        if (p > hi) {
            run_b += 1;
            if (run_b >= 9) return true;
        } else {
            run_b = 0;
        }
        if (p < lo) {
            run_d += 1;
            if (run_d >= 9) return true;
        } else {
            run_d = 0;
        }
    }
    return false;
}

fn harrisResponse5x5(img: []const u8, w: usize, x: usize, y: usize) f32 {
    var ixx: f32 = 0.0;
    var iyy: f32 = 0.0;
    var ixy: f32 = 0.0;
    var dy: i32 = -2;
    while (dy <= 2) : (dy += 1) {
        const ry: usize = @intCast(@as(i32, @intCast(y)) + dy);
        var dx: i32 = -2;
        while (dx <= 2) : (dx += 1) {
            const rx: usize = @intCast(@as(i32, @intCast(x)) + dx);
            const gx: f32 = @floatFromInt(@as(i32, img[ry * w + rx + 1]) - @as(i32, img[ry * w + rx - 1]));
            const gy: f32 = @floatFromInt(@as(i32, img[(ry + 1) * w + rx]) - @as(i32, img[(ry - 1) * w + rx]));
            ixx += gx * gx;
            iyy += gy * gy;
            ixy += gx * gy;
        }
    }
    const det = ixx * iyy - ixy * ixy;
    const trace = ixx + iyy;
    return det - 0.04 * trace * trace;
}

/// Computes oFAST intensity centroid orientation bin (0..29) over circular radius-11 patch.
fn computeOrientationBin(img: []const u8, w: usize, x: usize, y: usize) u8 {
    var m10: i32 = 0;
    var m01: i32 = 0;
    var dy: i32 = -11;
    while (dy <= 11) : (dy += 1) {
        const ry: usize = @intCast(@as(i32, @intCast(y)) + dy);
        const max_dx_sq: i32 = 121 - dy * dy;
        var dx: i32 = -11;
        while (dx <= 11) : (dx += 1) {
            if (dx * dx <= max_dx_sq) {
                const rx: usize = @intCast(@as(i32, @intCast(x)) + dx);
                const val: i32 = img[ry * w + rx];
                m10 += dx * val;
                m01 += dy * val;
            }
        }
    }
    var theta = std.math.atan2(@as(f32, @floatFromInt(m01)), @as(f32, @floatFromInt(m10)));
    if (theta < 0.0) theta += 2.0 * std.math.pi;
    const bin_f = theta * (@as(f32, @floatFromInt(lut.NUM_ANGLE_BINS)) / (2.0 * std.math.pi));
    const bin_i: i32 = @intFromFloat(@round(bin_f));
    return @intCast(@mod(bin_i, @as(i32, lut.NUM_ANGLE_BINS)));
}

/// Extracts 256-bit rotated rBRIEF descriptor using sign-extended i8 coordinates from LUT.
fn extractRotatedBrief(smooth: []const u8, w: usize, x: usize, y: usize, angle_bin: u8) [4]u64 {
    const pattern = &lut.ROTATED_BRIEF_LUT[angle_bin];
    var desc = [4]u64{ 0, 0, 0, 0 };
    const ix: i32 = @intCast(x);
    const iy: i32 = @intCast(y);

    for (0..4) |word_idx| {
        var word: u64 = 0;
        for (0..64) |bit_idx| {
            const pair = pattern[word_idx * 64 + bit_idx];
            // Explicit sign-extension of i8 offsets into i32
            const x1: usize = @intCast(ix + @as(i32, pair.x1));
            const y1: usize = @intCast(iy + @as(i32, pair.y1));
            const x2: usize = @intCast(ix + @as(i32, pair.x2));
            const y2: usize = @intCast(iy + @as(i32, pair.y2));
            if (smooth[y1 * w + x1] < smooth[y2 * w + x2]) {
                word |= (@as(u64, 1) << @intCast(bit_idx));
            }
        }
        desc[word_idx] = word;
    }
    return desc;
}

pub fn extractOrbFeatures(pyr: *Pyramid, out_kps: []Keypoint) usize {
    var cand_buf: [512]Keypoint = undefined;
    var cand_count: usize = 0;
    var score_map: [W0 * H0]f32 = undefined;

    const border: usize = 16; // Safe margin for 15-px rBRIEF + 11-px orientation centroid
    for (0..LEVELS) |lvl| {
        const dims = Pyramid.levelDims(lvl);
        if (dims.w <= border * 2 or dims.h <= border * 2) continue;

        const img = pyr.levelSlice(lvl);
        const smooth = pyr.smoothSlice(lvl);
        @memset(score_map[0 .. dims.w * dims.h], 0.0);

        for (border..dims.h - border) |y| {
            for (border..dims.w - border) |x| {
                if (isFast9Corner(img, dims.w, x, y, 16)) {
                    const r = harrisResponse5x5(img, dims.w, x, y);
                    if (r > 100.0) {
                        score_map[y * dims.w + x] = r;
                    }
                }
            }
        }

        // 3x3 Non-Maximum Suppression
        for (border..dims.h - border) |y| {
            for (border..dims.w - border) |x| {
                const s = score_map[y * dims.w + x];
                if (s <= 0.0) continue;

                var is_max = true;
                var dy: i32 = -1;
                while (dy <= 1 and is_max) : (dy += 1) {
                    const ry: usize = @intCast(@as(i32, @intCast(y)) + dy);
                    var dx: i32 = -1;
                    while (dx <= 1) : (dx += 1) {
                        if (dx == 0 and dy == 0) continue;
                        const rx: usize = @intCast(@as(i32, @intCast(x)) + dx);
                        if (score_map[ry * dims.w + rx] > s) {
                            is_max = false;
                            break;
                        }
                    }
                }
                if (is_max and cand_count < cand_buf.len) {
                    const bin = computeOrientationBin(img, dims.w, x, y);
                    const desc = extractRotatedBrief(smooth, dims.w, x, y, bin);
                    cand_buf[cand_count] = .{
                        .x = @intCast(x << @intCast(lvl)),
                        .y = @intCast(y << @intCast(lvl)),
                        .level = @intCast(lvl),
                        .angle_bin = bin,
                        .response = s,
                        .desc = desc,
                    };
                    cand_count += 1;
                }
            }
        }
    }

    // Sort descending by Harris response using std.sort.pdq
    std.sort.pdq(Keypoint, cand_buf[0..cand_count], {}, struct {
        fn lessThan(_: void, a: Keypoint, b: Keypoint) bool {
            return a.response > b.response;
        }
    }.lessThan);

    const n = @min(cand_count, @min(out_kps.len, MAX_FEATURES));
    @memcpy(out_kps[0..n], cand_buf[0..n]);
    return n;
}

pub inline fn hammingDistance(a: [4]u64, b: [4]u64) u32 {
    return @popCount(a[0] ^ b[0]) +
        @popCount(a[1] ^ b[1]) +
        @popCount(a[2] ^ b[2]) +
        @popCount(a[3] ^ b[3]);
}

pub fn matchDescriptors(kps_a: []const Keypoint, kps_b: []const Keypoint) struct { matches: u32, dist_sum: u32 } {
    var good_matches: u32 = 0;
    var dist_sum: u32 = 0;

    for (kps_a) |ka| {
        var best: u32 = 256;
        var second: u32 = 256;
        for (kps_b) |kb| {
            const d = hammingDistance(ka.desc, kb.desc);
            if (d < best) {
                second = best;
                best = d;
            } else if (d < second) {
                second = d;
            }
        }
        if (best <= 64 and best * 10 <= second * 8) {
            good_matches += 1;
            dist_sum += best;
        }
    }
    return .{ .matches = good_matches, .dist_sum = dist_sum };
}
