const std = @import("std");
const types = @import("types.zig");
const FrameYcc = types.FrameYcc;
const Plane = types.Plane;
const PaddedQ4Frame = types.PaddedQ4Frame;
const IntegralTable = types.IntegralTable;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;
const PAD = types.PAD;
const PAD_W = types.PAD_W;
const PAD_H = types.PAD_H;
const PATCH_RAD = types.PATCH_RAD;
const PATCH_SIDE = types.PATCH_SIDE;
const SUP_W = types.SUP_W;
const SUP_H = types.SUP_H;
const SAT_W = types.SAT_W;

const V4i = @Vector(4, i32);

inline fn mirrorIndex(i: isize, len: usize) usize {
    const ilen: isize = @intCast(len);
    var v = i;
    if (v < 0) v = -v;
    if (v >= ilen) v = 2 * ilen - 2 - v;
    return @intCast(std.math.clamp(v, 0, ilen - 1));
}

// Mirror-pads a YCbCr plane into PAD_W x PAD_H float buffer and Q2 fixed-point i32 buffer (x4 scale)
// so 4-lane SIMD squared differences can build exact u64 integral images with zero float drift.
fn padPlane(src: Plane, dst_f: Plane, dst_q: []i32) void {
    for (0..PAD_H) |py| {
        const sy = mirrorIndex(@as(isize, @intCast(py)) - @as(isize, PAD), HEIGHT);
        const srow = src.rowConst(sy);
        const drow_f = dst_f.row(py);
        const drow_q = dst_q[py * PAD_W .. (py + 1) * PAD_W];

        for (0..PAD_W) |px| {
            const sx = mirrorIndex(@as(isize, @intCast(px)) - @as(isize, PAD), WIDTH);
            const v = srow[sx];
            drow_f[px] = v;
            drow_q[px] = @intFromFloat(@round(v * 4.0));
        }
    }
}

pub fn preparePaddedFrame(src: FrameYcc, dst_f: FrameYcc, dst_q: PaddedQ4Frame) void {
    padPlane(src.y, dst_f.y, dst_q.y);
    padPlane(src.cb, dst_f.cb, dst_q.cb);
    padPlane(src.cr, dst_f.cr, dst_q.cr);
}

// Builds the 2D Summed Area Table (Integral Image) of joint luma+chroma squared differences
// for a fixed 3D displacement (dx, dy) between `center_q` and `ref_q`:
//   D(x, y) = 4 * dY^2 + dCb^2 + dCr^2   (in Q4^2 * 4 units => exact u64 prefix sum)
// Vectorizes squared differences 4 pixels at a time via @Vector(4, i32) SIMD.
pub fn buildOffsetIntegralImage(
    center_q: PaddedQ4Frame,
    ref_q: PaddedQ4Frame,
    dx: isize,
    dy: isize,
    sat: IntegralTable,
) void {
    // Top sentinel row (y = 0) is all zeros
    @memset(sat.data[0..SAT_W], 0);

    // Support region in padded coordinates starts at (PAD - PATCH_RAD, PAD - PATCH_RAD)
    const base_x: isize = @as(isize, PAD) - @as(isize, PATCH_RAD);
    const base_y: isize = @as(isize, PAD) - @as(isize, PATCH_RAD);

    for (0..SUP_H) |sy| {
        const cy: usize = @intCast(base_y + @as(isize, @intCast(sy)));
        const ry: usize = @intCast(base_y + @as(isize, @intCast(sy)) + dy);

        const c_y_row = center_q.y[cy * PAD_W ..];
        const r_y_row = ref_q.y[ry * PAD_W ..];
        const c_cb_row = center_q.cb[cy * PAD_W ..];
        const r_cb_row = ref_q.cb[ry * PAD_W ..];
        const c_cr_row = center_q.cr[cy * PAD_W ..];
        const r_cr_row = ref_q.cr[ry * PAD_W ..];

        const prev_sat = sat.data[sy * SAT_W .. (sy + 1) * SAT_W];
        const cur_sat = sat.data[(sy + 1) * SAT_W .. (sy + 2) * SAT_W];
        cur_sat[0] = 0;

        var row_sum: u64 = 0;
        var sx: usize = 0;
        const cx_start: usize = @intCast(base_x);
        const rx_start: usize = @intCast(base_x + dx);

        // Vectorized 4-wide SIMD squared-difference accumulation
        while (sx + 4 <= SUP_W) : (sx += 4) {
            const cx = cx_start + sx;
            const rx = rx_start + sx;

            const dy_v: V4i = @as(V4i, c_y_row[cx..][0..4].*) - @as(V4i, r_y_row[rx..][0..4].*);
            const dcb_v: V4i = @as(V4i, c_cb_row[cx..][0..4].*) - @as(V4i, r_cb_row[rx..][0..4].*);
            const dcr_v: V4i = @as(V4i, c_cr_row[cx..][0..4].*) - @as(V4i, r_cr_row[rx..][0..4].*);

            const sq_v = (dy_v * dy_v) * @as(V4i, @splat(4)) + (dcb_v * dcb_v) + (dcr_v * dcr_v);

            inline for (0..4) |lane| {
                row_sum += @as(u64, @intCast(sq_v[lane]));
                cur_sat[sx + lane + 1] = prev_sat[sx + lane + 1] + row_sum;
            }
        }

        // Scalar tail
        while (sx < SUP_W) : (sx += 1) {
            const cx = cx_start + sx;
            const rx = rx_start + sx;
            const dy_s = c_y_row[cx] - r_y_row[rx];
            const dcb_s = c_cb_row[cx] - r_cb_row[rx];
            const dcr_s = c_cr_row[cx] - r_cr_row[rx];
            const sq: u64 = @intCast(4 * dy_s * dy_s + dcb_s * dcb_s + dcr_s * dcr_s);
            row_sum += sq;
            cur_sat[sx + 1] = prev_sat[sx + 1] + row_sum;
        }
    }
}

// O(1) exact 7x7 summed-patch squared difference query from the 2D Summed Area Table
pub inline fn queryPatchSsd(sat: IntegralTable, x: usize, y: usize) u64 {
    const r0 = y * SAT_W;
    const r1 = (y + PATCH_SIDE) * SAT_W;
    return sat.data[r1 + x + PATCH_SIDE] + sat.data[r0 + x] -
        sat.data[r1 + x] - sat.data[r0 + x + PATCH_SIDE];
}
