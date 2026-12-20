const std = @import("std");
const types = @import("types.zig");
const Plane = types.Plane;
const GaussianPyramid = types.GaussianPyramid;
const PYR_LEVELS = types.PYR_LEVELS;

const V4 = @Vector(4, f32);

// Builds a 3-level Gaussian image pyramid using a separable 5-tap binomial filter
// [1, 4, 6, 4, 1] / 16 with 4-lane SIMD vectorization.
pub fn buildGaussianPyramid(src: Plane, pyr: *GaussianPyramid, scratch: Plane) void {
    // Level 0 is a direct copy of the full-resolution luma plane
    @memcpy(pyr.levels[0].data, src.data);

    for (1..PYR_LEVELS) |l| {
        downsample2x(pyr.levels[l - 1], pyr.levels[l], scratch);
    }
}

fn downsample2x(src: Plane, dst: Plane, scratch: Plane) void {
    const sw = src.w;
    const sh = src.h;
    const dw = dst.w;
    const dh = dst.h;

    const w1: V4 = @splat(1.0 / 16.0);
    const w4: V4 = @splat(4.0 / 16.0);
    const w6: V4 = @splat(6.0 / 16.0);

    // Horizontal 5-tap binomial pass into scratch (same dimensions as src)
    for (0..sh) |y| {
        const srow = src.rowConst(y);
        const trow = scratch.data[y * sw .. (y + 1) * sw];

        // Left border (x = 0, 1)
        for (0..@min(2, sw)) |x| {
            const ix: isize = @intCast(x);
            trow[x] = (src.getClamped(ix - 2, @intCast(y)) +
                4.0 * src.getClamped(ix - 1, @intCast(y)) +
                6.0 * srow[x] +
                4.0 * src.getClamped(ix + 1, @intCast(y)) +
                src.getClamped(ix + 2, @intCast(y))) * (1.0 / 16.0);
        }

        // Interior vectorized 4 pixels at a time using relaxed FMA
        var x: usize = 2;
        while (x + 6 <= sw) : (x += 4) {
            const vm2: V4 = srow[x - 2 ..][0..4].*;
            const vm1: V4 = srow[x - 1 ..][0..4].*;
            const v0: V4 = srow[x..][0..4].*;
            const vp1: V4 = srow[x + 1 ..][0..4].*;
            const vp2: V4 = srow[x + 2 ..][0..4].*;

            var acc = @mulAdd(V4, w6, v0, w1 * (vm2 + vp2));
            acc = @mulAdd(V4, w4, vm1 + vp1, acc);
            trow[x..][0..4].* = acc;
        }

        // Right tail
        while (x < sw) : (x += 1) {
            const ix: isize = @intCast(x);
            trow[x] = (src.getClamped(ix - 2, @intCast(y)) +
                4.0 * src.getClamped(ix - 1, @intCast(y)) +
                6.0 * srow[x] +
                4.0 * src.getClamped(ix + 1, @intCast(y)) +
                src.getClamped(ix + 2, @intCast(y))) * (1.0 / 16.0);
        }
    }

    // Vertical 5-tap binomial + 2x2 decimation into dst
    for (0..dh) |dy| {
        const sy: isize = @intCast(dy * 2);
        const y_m2: usize = @intCast(std.math.clamp(sy - 2, 0, @as(isize, @intCast(sh)) - 1));
        const y_m1: usize = @intCast(std.math.clamp(sy - 1, 0, @as(isize, @intCast(sh)) - 1));
        const y_0: usize = @intCast(std.math.clamp(sy, 0, @as(isize, @intCast(sh)) - 1));
        const y_p1: usize = @intCast(std.math.clamp(sy + 1, 0, @as(isize, @intCast(sh)) - 1));
        const y_p2: usize = @intCast(std.math.clamp(sy + 2, 0, @as(isize, @intCast(sh)) - 1));

        const r_m2 = scratch.data[y_m2 * sw .. (y_m2 + 1) * sw];
        const r_m1 = scratch.data[y_m1 * sw .. (y_m1 + 1) * sw];
        const r_0 = scratch.data[y_0 * sw .. (y_0 + 1) * sw];
        const r_p1 = scratch.data[y_p1 * sw .. (y_p1 + 1) * sw];
        const r_p2 = scratch.data[y_p2 * sw .. (y_p2 + 1) * sw];
        const drow = dst.row(dy);

        var dx: usize = 0;
        while (dx + 4 <= dw) : (dx += 4) {
            const sx0 = dx * 2;
            const vm2 = V4{ r_m2[sx0], r_m2[sx0 + 2], r_m2[sx0 + 4], r_m2[sx0 + 6] };
            const vm1 = V4{ r_m1[sx0], r_m1[sx0 + 2], r_m1[sx0 + 4], r_m1[sx0 + 6] };
            const v0 = V4{ r_0[sx0], r_0[sx0 + 2], r_0[sx0 + 4], r_0[sx0 + 6] };
            const vp1 = V4{ r_p1[sx0], r_p1[sx0 + 2], r_p1[sx0 + 4], r_p1[sx0 + 6] };
            const vp2 = V4{ r_p2[sx0], r_p2[sx0 + 2], r_p2[sx0 + 4], r_p2[sx0 + 6] };

            var acc = @mulAdd(V4, w6, v0, w1 * (vm2 + vp2));
            acc = @mulAdd(V4, w4, vm1 + vp1, acc);
            drow[dx..][0..4].* = acc;
        }
        while (dx < dw) : (dx += 1) {
            const sx = dx * 2;
            drow[dx] = (r_m2[sx] + 4.0 * r_m1[sx] + 6.0 * r_0[sx] + 4.0 * r_p1[sx] + r_p2[sx]) * (1.0 / 16.0);
        }
    }
}

// Robust blind noise standard deviation estimator using Immerkaer's 3x3
// zero-mean Laplacian-difference kernel [[1, -2, 1], [-2, 4, -2], [1, -2, 1]]
// combined with Median Absolute Deviation (MAD) via std.sort.pdq.
pub fn estimateNoiseSigma(plane: Plane, scratch_samples: []f32) f32 {
    const w = plane.w;
    const h = plane.h;
    var count: usize = 0;

    for (1..h - 1) |y| {
        const rm = plane.rowConst(y - 1);
        const r0 = plane.rowConst(y);
        const rp = plane.rowConst(y + 1);
        for (1..w - 1) |x| {
            const lap = (rm[x - 1] - 2.0 * rm[x] + rm[x + 1]) -
                2.0 * (r0[x - 1] - 2.0 * r0[x] + r0[x + 1]) +
                (rp[x - 1] - 2.0 * rp[x] + rp[x + 1]);
            scratch_samples[count] = @abs(lap);
            count += 1;
        }
    }

    if (count == 0) return 10.0;
    const slice = scratch_samples[0..count];
    std.sort.pdq(f32, slice, {}, std.sort.asc(f32));
    const mad = slice[count / 2];

    // Variance of kernel weights = 1+4+1+4+16+4+1+4+1 = 36 => sqrt(36) = 6.0
    // For Gaussian noise, MAD = 0.67448975 * 6.0 * sigma
    const sigma = mad / (6.0 * 0.67448975);
    return std.math.clamp(sigma, 2.0, 48.0);
}
