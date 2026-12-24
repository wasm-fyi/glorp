const MAX_PTS: usize = 512;

var out_x: [MAX_PTS]i32 = undefined;
var out_y: [MAX_PTS]i32 = undefined;
var copy_x: [MAX_PTS]i32 = undefined;
var out_len: usize = 0;

fn abs32(v: i32) i32 {
    return if (v < 0) -v else v;
}

fn flattenCubic(
    x0: i32, y0: i32,
    x1: i32, y1: i32,
    x2: i32, y2: i32,
    x3: i32, y3: i32,
    depth: u8,
) void {
    // Flatness test: distance of control points from chord midpoint approximation.
    const d1 = abs32(x0 + x3 - 2 * x1) + abs32(y0 + y3 - 2 * y1);
    const d2 = abs32(x0 + x3 - 2 * x2) + abs32(y0 + y3 - 2 * y2);

    if (depth >= 7 or (d1 + d2) < 48 or out_len >= MAX_PTS) {
        if (out_len < MAX_PTS) {
            out_x[out_len] = x3;
            out_y[out_len] = y3;
            out_len += 1;
        }
        return;
    }

    // de Casteljau midpoint subdivision.
    const x01 = (x0 + x1) >> 1;
    const y01 = (y0 + y1) >> 1;
    const x12 = (x1 + x2) >> 1;
    const y12 = (y1 + y2) >> 1;
    const x23 = (x2 + x3) >> 1;
    const y23 = (y2 + y3) >> 1;

    const x012 = (x01 + x12) >> 1;
    const y012 = (y01 + y12) >> 1;
    const x123 = (x12 + x23) >> 1;
    const y123 = (y12 + y23) >> 1;

    const xm = (x012 + x123) >> 1;
    const ym = (y012 + y123) >> 1;

    flattenCubic(x0, y0, x01, y01, x012, y012, xm, ym, depth + 1);
    flattenCubic(xm, ym, x123, y123, x23, y23, x3, y3, depth + 1);
}

export fn benchmark() u32 {
    var rng: u32 = 0x11335577;
    var acc: u32 = 0x811c9dc5;
    var total_segs: u32 = 0;

    for (0..32) |_| {
        out_len = 0;
        var pts: [8]i32 = undefined;
        for (0..8) |k| {
            rng = rng *% 1664525 +% 1013904223;
            pts[k] = @as(i32, @intCast((rng >> 16) % 4096)) - 2048;
        }
        out_x[0] = pts[0];
        out_y[0] = pts[1];
        out_len = 1;
        flattenCubic(pts[0], pts[1], pts[2], pts[3], pts[4], pts[5], pts[6], pts[7], 0);

        @memcpy(copy_x[0..out_len], out_x[0..out_len]);
        total_segs +%= @intCast(out_len);
        for (0..out_len) |i| {
            acc = (acc *% 16777619) ^ @as(u32, @bitCast(copy_x[i] +% out_y[i]));
        }
    }

    return acc ^ (total_segs *% 2654435761);
}
