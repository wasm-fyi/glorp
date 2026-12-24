const N: usize = 96;

var ax: [N]i32 = undefined;
var ay: [N]i32 = undefined;
var bx: [N]i32 = undefined;
var by: [N]i32 = undefined;
var bx_copy: [N]i32 = undefined;

fn orient(px: i32, py: i32, qx: i32, qy: i32, rx: i32, ry: i32) i32 {
    const cross: i64 = @as(i64, qx - px) * (ry - py) - @as(i64, qy - py) * (rx - px);
    if (cross > 0) return 1;
    if (cross < 0) return -1;
    return 0;
}

fn onSeg(px: i32, py: i32, qx: i32, qy: i32, rx: i32, ry: i32) bool {
    const minx = if (px < rx) px else rx;
    const maxx = if (px > rx) px else rx;
    const miny = if (py < ry) py else ry;
    const maxy = if (py > ry) py else ry;
    return qx >= minx and qx <= maxx and qy >= miny and qy <= maxy;
}

fn segIntersect(i: usize, j: usize) bool {
    const p1x = ax[i];
    const p1y = ay[i];
    const q1x = bx_copy[i];
    const q1y = by[i];
    const p2x = ax[j];
    const p2y = ay[j];
    const q2x = bx_copy[j];
    const q2y = by[j];

    // Fast bounding-box rejection.
    if ((if (p1x > q1x) p1x else q1x) < (if (p2x < q2x) p2x else q2x)) return false;
    if ((if (p2x > q2x) p2x else q2x) < (if (p1x < q1x) p1x else q1x)) return false;
    if ((if (p1y > q1y) p1y else q1y) < (if (p2y < q2y) p2y else q2y)) return false;
    if ((if (p2y > q2y) p2y else q2y) < (if (p1y < q1y) p1y else q1y)) return false;

    const o1 = orient(p1x, p1y, q1x, q1y, p2x, p2y);
    const o2 = orient(p1x, p1y, q1x, q1y, q2x, q2y);
    const o3 = orient(p2x, p2y, q2x, q2y, p1x, p1y);
    const o4 = orient(p2x, p2y, q2x, q2y, q1x, q1y);

    if (o1 != o2 and o3 != o4) return true;
    if (o1 == 0 and onSeg(p1x, p1y, p2x, p2y, q1x, q1y)) return true;
    if (o2 == 0 and onSeg(p1x, p1y, q2x, q2y, q1x, q1y)) return true;
    if (o3 == 0 and onSeg(p2x, p2y, p1x, p1y, q2x, q2y)) return true;
    if (o4 == 0 and onSeg(p2x, p2y, q1x, q1y, q2x, q2y)) return true;
    return false;
}

export fn benchmark() u32 {
    var rng: u32 = 0x22446688;
    for (0..N) |i| {
        rng = rng *% 1664525 +% 1013904223;
        ax[i] = @as(i32, @intCast((rng >> 16) % 1024)) - 512;
        rng = rng *% 1664525 +% 1013904223;
        ay[i] = @as(i32, @intCast((rng >> 16) % 1024)) - 512;
        rng = rng *% 1664525 +% 1013904223;
        bx[i] = ax[i] + @as(i32, @intCast((rng >> 16) % 301)) - 150;
        rng = rng *% 1664525 +% 1013904223;
        by[i] = ay[i] + @as(i32, @intCast((rng >> 16) % 301)) - 150;
    }

    @memcpy(bx_copy[0..N], bx[0..N]);

    var count: u32 = 0;
    var acc: u32 = 0x811c9dc5;
    for (0..N) |i| {
        for (i + 1..N) |j| {
            if (segIntersect(i, j)) {
                count +%= 1;
                acc = (acc *% 31) ^ @as(u32, @intCast((i << 8) | j));
            }
        }
    }
    return acc ^ (count *% 2654435761);
}
