const W: usize = 48;
const H: usize = 48;

var zbuf: [W * H]u16 = undefined;
var zsnap: [W * H]u16 = undefined;

fn edgeFn(ax: i32, ay: i32, bx: i32, by: i32, px: i32, py: i32) i32 {
    return (px -% ax) *% (by -% ay) -% (py -% ay) *% (bx -% ax);
}

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < W * H) : (i += 1) {
        zbuf[i] = 0xffff;
    }

    var seed: u32 = 0x7a627566;
    var tri: u32 = 0;
    while (tri < 40) : (tri += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const x0: i32 = @intCast((seed >> 24) % W);
        const y0: i32 = @intCast((seed >> 16) % H);
        const z0: i32 = 1000 +% @as(i32, @intCast((seed >> 8) & 4095));
        seed = seed *% 1664525 +% 1013904223;
        const x1: i32 = @intCast((seed >> 24) % W);
        const y1: i32 = @intCast((seed >> 16) % H);
        const z1: i32 = 1000 +% @as(i32, @intCast((seed >> 8) & 4095));
        seed = seed *% 1664525 +% 1013904223;
        const x2: i32 = @intCast((seed >> 24) % W);
        const y2: i32 = @intCast((seed >> 16) % H);
        const z2: i32 = 1000 +% @as(i32, @intCast((seed >> 8) & 4095));

        var area = edgeFn(x0, y0, x1, y1, x2, y2);
        if (area == 0) continue;
        var vx1 = x1;
        var vy1 = y1;
        var vz1 = z1;
        var vx2 = x2;
        var vy2 = y2;
        var vz2 = z2;
        if (area < 0) {
            vx1 = x2;
            vy1 = y2;
            vz1 = z2;
            vx2 = x1;
            vy2 = y1;
            vz2 = z1;
            area = -%area;
        }

        var min_x = if (x0 < vx1) x0 else vx1;
        if (vx2 < min_x) min_x = vx2;
        var max_x = if (x0 > vx1) x0 else vx1;
        if (vx2 > max_x) max_x = vx2;
        var min_y = if (y0 < vy1) y0 else vy1;
        if (vy2 < min_y) min_y = vy2;
        var max_y = if (y0 > vy1) y0 else vy1;
        if (vy2 > max_y) max_y = vy2;

        var py = min_y;
        while (py <= max_y) : (py += 1) {
            var px = min_x;
            while (px <= max_x) : (px += 1) {
                const w0 = edgeFn(vx1, vy1, vx2, vy2, px, py);
                const w1 = edgeFn(vx2, vy2, x0, y0, px, py);
                const w2 = edgeFn(x0, y0, vx1, vy1, px, py);
                if (w0 >= 0 and w1 >= 0 and w2 >= 0) {
                    const z_interp = @divTrunc(w0 *% z0 +% w1 *% vz1 +% w2 *% vz2, area);
                    const zu: u16 = @truncate(@as(u32, @intCast(if (z_interp < 0) 0 else if (z_interp > 65535) 65535 else z_interp)));
                    const idx: usize = @as(usize, @intCast(py)) * W + @as(usize, @intCast(px));
                    if (zu < zbuf[idx]) {
                        zbuf[idx] = zu;
                    }
                }
            }
        }
    }

    @memcpy(&zsnap, &zbuf);

    var acc: u32 = 2166136261;
    i = 0;
    while (i < W * H) : (i += 1) {
        acc = (acc ^ @as(u32, zsnap[i])) *% 16777619;
    }
    return acc;
}
