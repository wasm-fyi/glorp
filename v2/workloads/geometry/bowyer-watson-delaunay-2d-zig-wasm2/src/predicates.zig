const std = @import("std");

pub const Point = struct {
    ix: i64,
    iy: i64,
    x: f64,
    y: f64,
    morton: u64,

    pub fn init(ix: i64, iy: i64) Point {
        return .{
            .ix = ix,
            .iy = iy,
            .x = @floatFromInt(ix),
            .y = @floatFromInt(iy),
            .morton = encodeMorton(ix, iy),
        };
    }
};

pub const Circumcircle = struct {
    cx: f64,
    cy: f64,
    r2: f64,
};

fn part1By1(n_in: u32) u64 {
    var x: u64 = n_in;
    x = (x | (x << 16)) & 0x0000_FFFF_0000_FFFF;
    x = (x | (x << 8)) & 0x00FF_00FF_00FF_00FF;
    x = (x | (x << 4)) & 0x0F0F_0F0F_0F0F_0F0F;
    x = (x | (x << 2)) & 0x3333_3333_3333_3333;
    x = (x | (x << 1)) & 0x5555_5555_5555_5555;
    return x;
}

pub fn encodeMorton(ix: i64, iy: i64) u64 {
    const ux: u32 = @intCast(@max(@as(i64, 0), ix + 1_000_000));
    const uy: u32 = @intCast(@max(@as(i64, 0), iy + 1_000_000));
    return part1By1(ux) | (part1By1(uy) << 1);
}

/// Exact signed 2x area (CCW > 0, CW < 0, collinear == 0) using i128 arithmetic.
pub fn orient2d(a: Point, b: Point, c: Point) i128 {
    const ax: i128 = a.ix - c.ix;
    const ay: i128 = a.iy - c.iy;
    const bx: i128 = b.ix - c.ix;
    const by: i128 = b.iy - c.iy;
    return ax * by - ay * bx;
}

/// Exact 4x4 in-circle determinant for CCW triangle (a, b, c) and query point d.
/// Returns > 0 if d lies strictly inside circumcircle(a, b, c).
pub fn inCircleExact(a: Point, b: Point, c: Point, d: Point) i128 {
    const adx: i128 = a.ix - d.ix;
    const ady: i128 = a.iy - d.iy;
    const bdx: i128 = b.ix - d.ix;
    const bdy: i128 = b.iy - d.iy;
    const cdx: i128 = c.ix - d.ix;
    const cdy: i128 = c.iy - d.iy;

    const abdet: i128 = adx * bdy - bdx * ady;
    const bcdet: i128 = bdx * cdy - cdx * bdy;
    const cadet: i128 = cdx * ady - adx * cdy;

    const alift: i128 = adx * adx + ady * ady;
    const blift: i128 = bdx * bdx + bdy * bdy;
    const clift: i128 = cdx * cdx + cdy * cdy;

    return alift * bcdet + blift * cadet + clift * abdet;
}

pub fn computeCircumcircle(a: Point, b: Point, c: Point) Circumcircle {
    const ax = a.x;
    const ay = a.y;
    const bx = b.x - ax;
    const by = b.y - ay;
    const cx = c.x - ax;
    const cy = c.y - ay;

    const d = 2.0 * (bx * cy - by * cx);
    if (@abs(d) < 1e-18) {
        return .{ .cx = 0.0, .cy = 0.0, .r2 = std.math.inf(f64) };
    }
    const b2 = bx * bx + by * by;
    const c2 = cx * cx + cy * cy;
    const ux = (cy * b2 - by * c2) / d;
    const uy = (bx * c2 - cx * b2) / d;
    return .{
        .cx = ax + ux,
        .cy = ay + uy,
        .r2 = ux * ux + uy * uy,
    };
}
