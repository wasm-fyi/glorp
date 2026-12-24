const VERTS: usize = 48;

var px: [VERTS]i32 = undefined;
var py: [VERTS]i32 = undefined;
var poly_x: [VERTS]i32 = undefined;
var poly_y: [VERTS]i32 = undefined;

fn isLeft(x0: i32, y0: i32, x1: i32, y1: i32, qx: i32, qy: i32) i64 {
    return @as(i64, x1 - x0) * (qy - y0) - @as(i64, qx - x0) * (y1 - y0);
}

fn windingNumber(qx: i32, qy: i32) i32 {
    var wn: i32 = 0;
    for (0..VERTS) |i| {
        const j = (i + 1) % VERTS;
        const y0 = poly_y[i];
        const y1 = poly_y[j];
        if (y0 <= qy) {
            if (y1 > qy and isLeft(poly_x[i], y0, poly_x[j], y1, qx, qy) > 0) {
                wn += 1;
            }
        } else {
            if (y1 <= qy and isLeft(poly_x[i], y0, poly_x[j], y1, qx, qy) < 0) {
                wn -= 1;
            }
        }
    }
    return wn;
}

export fn benchmark() u32 {
    // Construct a non-convex star-like polygon with alternating inner/outer radii.
    const cos_tab = [16]i32{ 1000, 924, 707, 383, 0, -383, -707, -924, -1000, -924, -707, -383, 0, 383, 707, 924 };
    const sin_tab = [16]i32{ 0, 383, 707, 924, 1000, 924, 707, 383, 0, -383, -707, -924, -1000, -924, -707, -383 };

    for (0..VERTS) |i| {
        const ang = (i * 16) / VERTS;
        const rad: i32 = if ((i & 1) == 0) 450 else 180;
        px[i] = @divTrunc(rad * cos_tab[ang & 15], 1000);
        py[i] = @divTrunc(rad * sin_tab[ang & 15], 1000);
    }

    @memcpy(poly_x[0..VERTS], px[0..VERTS]);
    @memcpy(poly_y[0..VERTS], py[0..VERTS]);

    var inside_cnt: u32 = 0;
    var acc: u32 = 0x811c9dc5;
    var rng: u32 = 0x76543210;

    for (0..2048) |q| {
        rng = rng *% 1664525 +% 1013904223;
        const qx: i32 = @as(i32, @intCast((rng >> 16) % 1024)) - 512;
        rng = rng *% 1664525 +% 1013904223;
        const qy: i32 = @as(i32, @intCast((rng >> 16) % 1024)) - 512;
        const wn = windingNumber(qx, qy);
        if (wn != 0) {
            inside_cnt +%= 1;
            acc = (acc *% 33) ^ @as(u32, @intCast(q));
        }
    }

    return acc ^ (inside_cnt *% 2654435761);
}
