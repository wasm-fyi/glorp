const VERTS: usize = 32;

var vx_src: [VERTS]i32 = undefined;
var vy_src: [VERTS]i32 = undefined;
var vx: [VERTS]i32 = undefined;
var vy: [VERTS]i32 = undefined;
var active: [VERTS]usize = undefined;

fn cross2(ax: i32, ay: i32, bx: i32, by: i32, cx: i32, cy: i32) i64 {
    return @as(i64, bx - ax) * (cy - ay) - @as(i64, by - ay) * (cx - ax);
}

fn ptInTri(px: i32, py: i32, ax: i32, ay: i32, bx: i32, by: i32, cx: i32, cy: i32) bool {
    const c1 = cross2(ax, ay, bx, by, px, py);
    const c2 = cross2(bx, by, cx, cy, px, py);
    const c3 = cross2(cx, cy, ax, ay, px, py);
    return c1 >= 0 and c2 >= 0 and c3 >= 0;
}

export fn benchmark() u32 {
    const cos_tab = [16]i32{ 1000, 924, 707, 383, 0, -383, -707, -924, -1000, -924, -707, -383, 0, 383, 707, 924 };
    const sin_tab = [16]i32{ 0, 383, 707, 924, 1000, 924, 707, 383, 0, -383, -707, -924, -1000, -924, -707, -383 };

    var hash: u32 = 0x811c9dc5;
    var tri_count: u32 = 0;

    for (0..24) |poly| {
        for (0..VERTS) |i| {
            const ang = (i * 16) / VERTS;
            const rad: i32 = if ((i & 1) == 0)
                400 + @as(i32, @intCast((poly * 17 + i * 7) % 100))
            else
                220 + @as(i32, @intCast((poly * 13 + i * 5) % 80));
            vx_src[i] = @divTrunc(rad * cos_tab[ang & 15], 1000);
            vy_src[i] = @divTrunc(rad * sin_tab[ang & 15], 1000);
        }

        @memcpy(vx[0..VERTS], vx_src[0..VERTS]);
        @memcpy(vy[0..VERTS], vy_src[0..VERTS]);

        var rem: usize = VERTS;
        for (0..VERTS) |i| active[i] = i;

        var total_area2: i64 = 0;
        var guard: usize = 0;
        while (rem > 2 and guard < 128) : (guard += 1) {
            var clipped = false;
            for (0..rem) |i| {
                const prev = active[(i + rem - 1) % rem];
                const curr = active[i];
                const next = active[(i + 1) % rem];
                const area2 = cross2(vx[prev], vy[prev], vx[curr], vy[curr], vx[next], vy[next]);
                if (area2 <= 0) continue;

                var empty = true;
                for (0..rem) |k| {
                    const idx = active[k];
                    if (idx == prev or idx == curr or idx == next) continue;
                    if (ptInTri(vx[idx], vy[idx], vx[prev], vy[prev], vx[curr], vy[curr], vx[next], vy[next])) {
                        empty = false;
                        break;
                    }
                }
                if (empty) {
                    total_area2 += area2;
                    tri_count +%= 1;
                    // Remove vertex i from active ring.
                    var m = i;
                    while (m + 1 < rem) : (m += 1) active[m] = active[m + 1];
                    rem -= 1;
                    clipped = true;
                    break;
                }
            }
            if (!clipped) break;
        }
        hash = (hash *% 16777619) ^ @as(u32, @truncate(@as(u64, @bitCast(total_area2))));
    }

    return hash ^ (tri_count *% 2654435761);
}
