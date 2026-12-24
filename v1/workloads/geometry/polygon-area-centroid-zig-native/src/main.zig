const VERTS: usize = 64;

var vx: [VERTS]i32 = undefined;
var vy: [VERTS]i32 = undefined;
var vx_work: [VERTS]i32 = undefined;
var vy_work: [VERTS]i32 = undefined;

fn isqrt(v: u64) u32 {
    var x = v;
    var r: u64 = 0;
    var bit: u64 = @as(u64, 1) << 62;
    while (bit > x) bit >>= 2;
    while (bit != 0) {
        if (x >= r + bit) {
            x -= r + bit;
            r = (r >> 1) + bit;
        } else {
            r >>= 1;
        }
        bit >>= 2;
    }
    return @intCast(r);
}

export fn benchmark() u32 {
    // Precomputed 16-step unit circle table (scaled by 1000) repeated around 64 vertices.
    const cos_tab = [16]i32{ 1000, 924, 707, 383, 0, -383, -707, -924, -1000, -924, -707, -383, 0, 383, 707, 924 };
    const sin_tab = [16]i32{ 0, 383, 707, 924, 1000, 924, 707, 383, 0, -383, -707, -924, -1000, -924, -707, -383 };

    var acc: u32 = 0x811c9dc5;
    for (0..32) |poly| {
        const cx: i32 = @intCast((poly * 73) % 500);
        const cy: i32 = @intCast((poly * 41) % 500);
        for (0..VERTS) |k| {
            const ang = (k * 16) / VERTS;
            const rad: i32 = 200 + @as(i32, @intCast(((k * 13 + poly * 7) % 120)));
            vx[k] = cx + @divTrunc(rad * cos_tab[ang & 15], 1000);
            vy[k] = cy + @divTrunc(rad * sin_tab[ang & 15], 1000);
        }

        @memcpy(vx_work[0..VERTS], vx[0..VERTS]);
        @memcpy(vy_work[0..VERTS], vy[0..VERTS]);

        var area2: i64 = 0;
        var perim: u64 = 0;
        var minx: i32 = vx_work[0];
        var maxx: i32 = vx_work[0];
        var miny: i32 = vy_work[0];
        var maxy: i32 = vy_work[0];

        for (0..VERTS) |i| {
            const j = (i + 1) % VERTS;
            const x0 = vx_work[i];
            const y0 = vy_work[i];
            const x1 = vx_work[j];
            const y1 = vy_work[j];
            area2 += @as(i64, x0) * y1 - @as(i64, x1) * y0;
            const dx: i64 = x1 - x0;
            const dy: i64 = y1 - y0;
            perim += isqrt(@intCast(dx * dx + dy * dy));
            if (x0 < minx) minx = x0;
            if (x0 > maxx) maxx = x0;
            if (y0 < miny) miny = y0;
            if (y0 > maxy) maxy = y0;
        }

        const bbox: u32 = @bitCast((maxx - minx) +% (maxy - miny));
        acc = (acc *% 16777619) ^ @as(u32, @truncate(@as(u64, @bitCast(area2)))) ^ @as(u32, @truncate(perim)) ^ bbox;
    }
    return acc;
}
